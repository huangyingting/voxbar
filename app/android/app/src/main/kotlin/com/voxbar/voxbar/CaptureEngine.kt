package com.voxbar.voxbar

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioPlaybackCaptureConfiguration
import android.media.AudioRecord
import android.media.MediaRecorder
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.EventChannel
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.min
import kotlin.math.sqrt

/**
 * The recording itself: microphone (and system audio) capture, the WAV on
 * disk and the live audio sent to Dart. It belongs to the process, not to
 * the activity, so a recording goes on when Android destroys the activity
 * (the app swiped away from Recents, reclaimed with the screen off) while
 * the recording service keeps the process alive.
 */
object CaptureEngine {
    /** Live audio frames waiting for Dart before new ones are dropped from
     *  the live stream (the WAV still gets every sample): ~5 s. */
    private const val MAX_PENDING_FRAMES = 50

    private val mainHandler = Handler(Looper.getMainLooper())
    private var appContext: Context? = null

    val isRecording = AtomicBoolean(false)
    val isPaused = AtomicBoolean(false)
    val dropMicOnce = AtomicBoolean(false)
    val isMicMuted = AtomicBoolean(false)
    val micEnabled = AtomicBoolean(true)
    val voiceProcessing = AtomicBoolean(false)
    private val voiceEffects = mutableListOf<android.media.audiofx.AudioEffect>()

    /** The platform's echo canceller, noise suppressor and gain control on
     *  [sessionId], where the phone has them. */
    private fun attachVoiceEffects(sessionId: Int) {
        releaseVoiceEffects()
        listOfNotNull(
            if (android.media.audiofx.AcousticEchoCanceler.isAvailable())
                android.media.audiofx.AcousticEchoCanceler.create(sessionId) else null,
            if (android.media.audiofx.NoiseSuppressor.isAvailable())
                android.media.audiofx.NoiseSuppressor.create(sessionId) else null,
            if (android.media.audiofx.AutomaticGainControl.isAvailable())
                android.media.audiofx.AutomaticGainControl.create(sessionId) else null,
        ).forEach { effect ->
            try {
                effect.enabled = true
                synchronized(voiceEffects) { voiceEffects.add(effect) }
            } catch (_: Exception) {
                effect.release()
            }
        }
    }

    // The capture thread reopens the recorder; stop() runs on the main one.
    private fun releaseVoiceEffects() = synchronized(voiceEffects) {
        voiceEffects.forEach { it.release() }
        voiceEffects.clear()
    }

    @Volatile var currentLevel: Double = 0.0
    @Volatile var currentSystemLevel: Double = 0.0
    @Volatile var currentOutputPath: String = ""
    @Volatile var pcmSink: EventChannel.EventSink? = null

    /** Told on the main thread when the microphone is taken by a call or
     *  another app (true) and when it is back (false). */
    @Volatile var onInterruption: ((Boolean) -> Unit)? = null
    @Volatile private var micSessionId = 0
    @Volatile private var micSilenced = false
    private var captureThread: Thread? = null
    private var systemCaptureThread: Thread? = null
    var mediaProjection: MediaProjection? = null

    // Screen-capture consent, redeemed for a MediaProjection only once the
    // recording service runs as a mediaProjection foreground service
    // (Android 14 rejects getMediaProjection() before that).
    var projectionGrantCode = 0
    var projectionGrant: Intent? = null

    private val pendingFrames = AtomicInteger(0)

    /** Live frames dropped because Dart wasn't taking them. */
    @Volatile var droppedFrames = 0
        private set

    /** Sends a frame to Dart on the main thread, unless too many wait. */
    private fun deliver(payload: Map<String, Any>) {
        if (pcmSink == null) return
        if (pendingFrames.get() >= MAX_PENDING_FRAMES) {
            if (droppedFrames++ % 100 == 0) {
                android.util.Log.w("VoxBar", "Dart isn't taking live audio: $droppedFrames frames dropped")
            }
            return
        }
        pendingFrames.incrementAndGet()
        mainHandler.post {
            pendingFrames.decrementAndGet()
            pcmSink?.success(payload)
        }
    }

    /** What Dart needs to pick up a recording it didn't start in this run. */
    fun status(): Map<String, Any> = mapOf(
        "recording" to isRecording.get(),
        "paused" to isPaused.get(),
        "filePath" to currentOutputPath,
        "droppedFrames" to droppedFrames,
    )

    private fun deviceTypeLabel(type: Int): String = when (type) {
        AudioDeviceInfo.TYPE_BUILTIN_MIC -> "Built-in Mic"
        AudioDeviceInfo.TYPE_WIRED_HEADSET -> "Wired Headset"
        AudioDeviceInfo.TYPE_BLUETOOTH_SCO -> "Bluetooth Mic"
        AudioDeviceInfo.TYPE_USB_DEVICE, AudioDeviceInfo.TYPE_USB_HEADSET -> "USB Mic"
        else -> "Audio Input"
    }

    fun start(context: Context, outputPath: String): Boolean {
        appContext = context.applicationContext
        stop()
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO)
            != PackageManager.PERMISSION_GRANTED
        ) {
            return false
        }

        val sampleRate = 16000
        val channelConfig = AudioFormat.CHANNEL_IN_MONO
        val encoding = AudioFormat.ENCODING_PCM_16BIT
        val minBuf = AudioRecord.getMinBufferSize(sampleRate, channelConfig, encoding)
            .coerceAtLeast(3200)

        // The plain microphone tuned for speech recognition, or, when asked,
        // the system's voice processing for calls (echo cancelling, noise
        // suppression and gain, often on the audio DSP).
        val processed = voiceProcessing.get()
        fun openRecorder(): AudioRecord? {
            val r = try {
                AudioRecord(
                    if (processed) MediaRecorder.AudioSource.VOICE_COMMUNICATION
                    else MediaRecorder.AudioSource.VOICE_RECOGNITION,
                    sampleRate,
                    channelConfig,
                    encoding,
                    minBuf * 2
                )
            } catch (_: Exception) {
                return null
            }
            if (r.state != AudioRecord.STATE_INITIALIZED) {
                r.release()
                return null
            }
            if (processed) attachVoiceEffects(r.audioSessionId)
            return r
        }

        val first = openRecorder() ?: return false

        currentOutputPath = outputPath
        isRecording.set(true)
        isPaused.set(false)
        first.startRecording()
        micSessionId = first.audioSessionId
        micSilenced = false
        registerInputDeviceWatch()
        registerSilencedWatch()

        captureThread = Thread {
            var recorder: AudioRecord? = first
            val outFile = File(outputPath)
            outFile.parentFile?.mkdirs()
            val raf = RandomAccessFile(outFile, "rw")
            raf.setLength(0)
            writeWavHeader(raf, sampleRate, 1, 16, 0)
            var totalBytes = 0
            val buffer = ShortArray(1600) // 100ms at 16kHz
            try {
                while (isRecording.get()) {
                    val r = recorder
                    val read = if (dropMicOnce.getAndSet(false)) {
                        AudioRecord.ERROR_DEAD_OBJECT
                    } else {
                        r?.read(buffer, 0, buffer.size) ?: AudioRecord.ERROR_DEAD_OBJECT
                    }
                    if (read < 0) {
                        // The input went away (a headset connected or
                        // disconnected, the audio server restarted): open
                        // the microphone again and keep the recording's
                        // timeline by filling the gap with silence.
                        android.util.Log.w("VoxBar", "Microphone read failed ($read); reopening")
                        val lostAt = System.currentTimeMillis()
                        r?.let {
                            try { it.stop() } catch (_: Exception) {}
                            it.release()
                        }
                        recorder = null
                        var backoff = 100L
                        while (isRecording.get() && recorder == null) {
                            Thread.sleep(backoff)
                            val again = openRecorder()
                            if (again != null) {
                                try {
                                    again.startRecording()
                                } catch (_: Exception) {}
                                if (again.recordingState == AudioRecord.RECORDSTATE_RECORDING) {
                                    recorder = again
                                    micSessionId = again.audioSessionId
                                } else {
                                    again.release()
                                }
                            }
                            backoff = min(backoff * 2, 2000L)
                        }
                        val gapBytes = (((System.currentTimeMillis() - lostAt) * sampleRate / 1000) * 2)
                            .toInt().coerceIn(0, sampleRate * 2 * 60)
                        if (gapBytes > 0 && !isPaused.get()) {
                            raf.write(ByteArray(gapBytes))
                            totalBytes += gapBytes
                        }
                        android.util.Log.i("VoxBar", "Microphone reopened after ${System.currentTimeMillis() - lostAt} ms")
                        continue
                    }
                    val active = !isPaused.get() && micEnabled.get() && !isMicMuted.get()
                    if (read > 0 && active) {
                        var sumSq = 0.0
                        val byteBuf = ByteBuffer.allocate(read * 2).order(ByteOrder.LITTLE_ENDIAN)
                        for (i in 0 until read) {
                            val s = buffer[i]
                            val norm = s.toDouble() / 32768.0
                            sumSq += norm * norm
                            byteBuf.putShort(s)
                        }
                        val rms = sqrt(sumSq / read)
                        currentLevel = min(1.0, (rms * 3.2).coerceAtLeast(0.02))
                        val bytes = byteBuf.array()
                        raf.write(bytes)
                        totalBytes += bytes.size

                        if (pcmSink != null) {
                            val payload = mapOf(
                                "channel" to "mic",
                                "sampleRate" to sampleRate,
                                "rms" to rms,
                                "timestampMs" to System.currentTimeMillis(),
                                "pcm16" to bytes
                            )
                            deliver(payload)
                        }
                    } else if (!active) {
                        currentLevel = 0.0
                        Thread.sleep(40)
                    }
                }
            } finally {
                writeWavHeader(raf, sampleRate, 1, 16, totalBytes)
                raf.close()
                recorder?.let {
                    try { it.stop() } catch (_: Exception) {}
                    it.release()
                }
                currentLevel = 0.0
            }
        }.also { it.start() }

        // Android 10+ MediaProjection AudioPlaybackCapture for Zoom/Teams/WeChat/Meet system audio
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && projectionGrant != null) {
            if (redeemProjectionGrant()) {
                startAndroidSystemAudioCapture(sampleRate)
            } else {
                // The recording service may not have entered the foreground yet.
                Handler(Looper.getMainLooper()).postDelayed({
                    if (isRecording.get() && redeemProjectionGrant()) {
                        startAndroidSystemAudioCapture(sampleRate)
                    }
                }, 500)
            }
        }

        return true
    }

    /** Turns the stored consent into a MediaProjection; false to retry later. */
    private fun redeemProjectionGrant(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return false
        val grant = projectionGrant ?: return mediaProjection != null
        val mpm = appContext?.getSystemService(Context.MEDIA_PROJECTION_SERVICE) as? MediaProjectionManager
            ?: return false
        return try {
            mediaProjection = mpm.getMediaProjection(projectionGrantCode, grant)
            projectionGrant = null
            mediaProjection != null
        } catch (_: SecurityException) {
            false
        }
    }

    private fun startAndroidSystemAudioCapture(sampleRate: Int) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return
        val proj = mediaProjection ?: return
        try {
            val config = AudioPlaybackCaptureConfiguration.Builder(proj)
                .addMatchingUsage(AudioAttributes.USAGE_MEDIA)
                .addMatchingUsage(AudioAttributes.USAGE_GAME)
                .addMatchingUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                .addMatchingUsage(AudioAttributes.USAGE_UNKNOWN)
                .build()
            val format = AudioFormat.Builder()
                .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                .setSampleRate(sampleRate)
                .setChannelMask(AudioFormat.CHANNEL_IN_MONO)
                .build()
            val minBuf = AudioRecord.getMinBufferSize(
                sampleRate,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT
            ).coerceAtLeast(3200)
            val sysRecorder = AudioRecord.Builder()
                .setAudioFormat(format)
                .setBufferSizeInBytes(minBuf * 2)
                .setAudioPlaybackCaptureConfig(config)
                .build()
            if (sysRecorder.state != AudioRecord.STATE_INITIALIZED) {
                sysRecorder.release()
                return
            }
            sysRecorder.startRecording()
            systemCaptureThread = Thread {
                val buf = ShortArray(1600)
                try {
                    while (isRecording.get()) {
                        val read = sysRecorder.read(buf, 0, buf.size)
                        val active = !isPaused.get()
                        if (read > 0 && active) {
                            var sumSq = 0.0
                            val byteBuf = ByteBuffer.allocate(read * 2).order(ByteOrder.LITTLE_ENDIAN)
                            for (i in 0 until read) {
                                val s = buf[i]
                                val norm = s.toDouble() / 32768.0
                                sumSq += norm * norm
                                byteBuf.putShort(s)
                            }
                            val rms = sqrt(sumSq / read)
                            currentSystemLevel = min(1.0, (rms * 3.2).coerceAtLeast(0.0))
                            if (pcmSink != null) {
                                val payload = mapOf(
                                    "channel" to "system",
                                    "sampleRate" to sampleRate,
                                    "rms" to rms,
                                    "timestampMs" to System.currentTimeMillis(),
                                    "pcm16" to byteBuf.array()
                                )
                                deliver(payload)
                            }
                        } else if (!active) {
                            currentSystemLevel = 0.0
                            Thread.sleep(40)
                        }
                    }
                } finally {
                    sysRecorder.stop()
                    sysRecorder.release()
                    currentSystemLevel = 0.0
                }
            }.also { it.start() }
        } catch (_: Exception) {
            currentSystemLevel = 0.0
        }
    }

    /// Logs microphones coming and going (a Bluetooth or wired headset)
    /// while recording; a lost input is reopened by the capture loop.
    private var inputDeviceWatch: android.media.AudioDeviceCallback? = null

    private fun registerInputDeviceWatch() {
        if (inputDeviceWatch != null) return
        val am = appContext?.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
        val watch = object : android.media.AudioDeviceCallback() {
            override fun onAudioDevicesAdded(added: Array<out AudioDeviceInfo>) {
                for (d in added) if (d.isSource) {
                    android.util.Log.i("VoxBar", "Input added: ${deviceTypeLabel(d.type)}")
                }
            }

            override fun onAudioDevicesRemoved(removed: Array<out AudioDeviceInfo>) {
                for (d in removed) if (d.isSource) {
                    android.util.Log.i("VoxBar", "Input removed: ${deviceTypeLabel(d.type)}")
                }
            }
        }
        am.registerAudioDeviceCallback(watch, mainHandler)
        inputDeviceWatch = watch
    }

    private fun unregisterInputDeviceWatch() {
        val watch = inputDeviceWatch ?: return
        (appContext?.getSystemService(Context.AUDIO_SERVICE) as? AudioManager)
            ?.unregisterAudioDeviceCallback(watch)
        inputDeviceWatch = null
    }

    /// Android 10+: a phone call (or another app with priority) silences
    /// this recording without an error; tell Dart so the note says why it
    /// went quiet.
    private var silencedWatch: AudioManager.AudioRecordingCallback? = null

    private fun registerSilencedWatch() {
        if (silencedWatch != null || Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return
        val am = appContext?.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
        val watch = object : AudioManager.AudioRecordingCallback() {
            override fun onRecordingConfigChanged(
                configs: MutableList<android.media.AudioRecordingConfiguration>
            ) {
                val ours = configs.firstOrNull { it.clientAudioSessionId == micSessionId }
                    ?: return
                val silenced = ours.isClientSilenced
                if (silenced == micSilenced) return
                micSilenced = silenced
                android.util.Log.i("VoxBar", "Microphone ${if (silenced) "taken by another app" else "back"}")
                onInterruption?.invoke(silenced)
            }
        }
        am.registerAudioRecordingCallback(watch, mainHandler)
        silencedWatch = watch
    }

    private fun unregisterSilencedWatch() {
        val watch = silencedWatch ?: return
        (appContext?.getSystemService(Context.AUDIO_SERVICE) as? AudioManager)
            ?.unregisterAudioRecordingCallback(watch)
        silencedWatch = null
        if (micSilenced) {
            micSilenced = false
            onInterruption?.invoke(false)
        }
    }

    fun stop(): String {
        isRecording.set(false)
        unregisterInputDeviceWatch()
        unregisterSilencedWatch()
        captureThread?.join(1500)
        captureThread = null
        systemCaptureThread?.join(1500)
        systemCaptureThread = null
        releaseVoiceEffects()
        currentLevel = 0.0
        currentSystemLevel = 0.0
        // Each recording asks for screen-capture consent again (Android 14+).
        try {
            mediaProjection?.stop()
        } catch (_: Exception) {}
        mediaProjection = null
        projectionGrant = null
        return currentOutputPath
    }

    private fun writeWavHeader(
        raf: RandomAccessFile,
        sampleRate: Int,
        channels: Int,
        bitsPerSample: Int,
        dataBytes: Int
    ) {
        val byteRate = sampleRate * channels * (bitsPerSample / 8)
        val blockAlign = channels * (bitsPerSample / 8)
        val header = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN)
        header.put("RIFF".toByteArray())
        header.putInt(36 + dataBytes)
        header.put("WAVE".toByteArray())
        header.put("fmt ".toByteArray())
        header.putInt(16)
        header.putShort(1)
        header.putShort(channels.toShort())
        header.putInt(sampleRate)
        header.putInt(byteRate)
        header.putShort(blockAlign.toShort())
        header.putShort(bitsPerSample.toShort())
        header.put("data".toByteArray())
        header.putInt(dataBytes)
        raf.seek(0)
        raf.write(header.array())
    }
}
