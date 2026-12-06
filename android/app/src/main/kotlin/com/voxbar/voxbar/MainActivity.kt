package com.voxbar.voxbar

import android.Manifest
import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.hardware.biometrics.BiometricPrompt
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.MediaPlayer
import android.media.MediaRecorder
import android.media.PlaybackParams
import android.os.Build
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.min
import kotlin.math.sqrt

class MainActivity : FlutterActivity() {
    private val channelName = "com.voxbar.app/audio_capture"
    private val pcmChannelName = "com.voxbar.app/audio_pcm"
    private val playbackChannelName = "com.voxbar.app/audio_playback"
    private val backgroundChannelName = "com.voxbar.app/background_capture"
    private val securityChannelName = "com.voxbar.app/security"
    private val mainHandler = Handler(Looper.getMainLooper())
    private val isRecording = AtomicBoolean(false)
    private val isPaused = AtomicBoolean(false)
    private val isMicMuted = AtomicBoolean(false)
    private val micEnabled = AtomicBoolean(true)
    @Volatile private var currentLevel: Double = 0.0
    @Volatile private var currentOutputPath: String = ""
    @Volatile private var pcmSink: EventChannel.EventSink? = null
    private var captureThread: Thread? = null
    private var mediaPlayer: MediaPlayer? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, pcmChannelName)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    pcmSink = events
                }

                override fun onCancel(arguments: Any?) {
                    pcmSink = null
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startCapture" -> {
                        val outputPath = call.argument<String>("outputPath")
                            ?: File(cacheDir, "voxbar_capture.wav").absolutePath
                        micEnabled.set(call.argument<Boolean>("micEnabled") ?: true)
                        isMicMuted.set(false)
                        val started = startAudioCapture(outputPath)
                        result.success(
                            mapOf(
                                "ok" to started,
                                "filePath" to currentOutputPath,
                                "engine" to "Android AudioRecord (16kHz PCM)"
                            )
                        )
                    }
                    "pauseCapture" -> {
                        isPaused.set(true)
                        currentLevel = 0.0
                        result.success(null)
                    }
                    "resumeCapture" -> {
                        isPaused.set(false)
                        result.success(null)
                    }
                    "stopCapture" -> {
                        val path = stopAudioCapture()
                        result.success(mapOf("filePath" to path))
                    }
                    "getAudioLevel" -> {
                        result.success(currentLevel)
                    }
                    "getAudioLevels" -> {
                        result.success(mapOf("mic" to currentLevel, "system" to 0.0))
                    }
                    "setMicMuted" -> {
                        val muted = call.argument<Boolean>("muted") ?: false
                        isMicMuted.set(muted)
                        if (muted) currentLevel = 0.0
                        result.success(muted)
                    }
                    "setCaptureStreamEnabled" -> {
                        val ch = call.argument<String>("channel") ?: "mic"
                        val en = call.argument<Boolean>("enabled") ?: true
                        if (ch == "mic") {
                            micEnabled.set(en)
                            if (!en) currentLevel = 0.0
                        }
                        result.success(en)
                    }
                    "listDevices" -> {
                        result.success(listAudioDevices())
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, playbackChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "play" -> {
                        val path = call.argument<String>("path") ?: ""
                        val posMs = call.argument<Int>("positionMs") ?: 0
                        val speed = (call.argument<Double>("speed") ?: 1.0).toFloat()
                        result.success(playAudioFile(path, posMs, speed))
                    }
                    "pause" -> {
                        mediaPlayer?.takeIf { it.isPlaying }?.pause()
                        result.success(true)
                    }
                    "stop" -> {
                        stopMediaPlayer()
                        result.success(true)
                    }
                    "seek" -> {
                        val posMs = call.argument<Int>("positionMs") ?: 0
                        mediaPlayer?.seekTo(posMs)
                        result.success(true)
                    }
                    "setSpeed" -> {
                        val speed = (call.argument<Double>("speed") ?: 1.0).toFloat()
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                            mediaPlayer?.let { mp ->
                                mp.playbackParams = PlaybackParams().setSpeed(speed.coerceIn(0.5f, 2.5f))
                            }
                        }
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, backgroundChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startBackgroundRecording" -> {
                        val title = call.argument<String>("title") ?: "VoxBar Recording"
                        val includeSystem = call.argument<Boolean>("includeSystemAudio") ?: false
                        val intent = Intent(this, VoxBarRecordingService::class.java).apply {
                            putExtra(VoxBarRecordingService.EXTRA_TITLE, title)
                            putExtra(VoxBarRecordingService.EXTRA_INCLUDE_SYSTEM, includeSystem)
                        }
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            startForegroundService(intent)
                        } else {
                            startService(intent)
                        }
                        result.success(true)
                    }
                    "stopBackgroundRecording" -> {
                        stopService(Intent(this, VoxBarRecordingService::class.java))
                        result.success(true)
                    }
                    "getSharedInboxPath" -> {
                        val inbox = File(filesDir, "shared_inbox")
                        inbox.mkdirs()
                        result.success(inbox.absolutePath)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, securityChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "authenticateBiometric" -> {
                        val reason = call.argument<String>("reason") ?: "Unlock VoxBar Vault"
                        authenticateBiometric(reason, result)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun playAudioFile(path: String, positionMs: Int, speed: Float): Boolean {
        return try {
            stopMediaPlayer()
            val mp = MediaPlayer().apply {
                setDataSource(path)
                prepare()
                if (positionMs > 0) seekTo(positionMs)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    playbackParams = PlaybackParams().setSpeed(speed.coerceIn(0.5f, 2.5f))
                }
                start()
            }
            mediaPlayer = mp
            true
        } catch (_: Exception) {
            stopMediaPlayer()
            false
        }
    }

    private fun stopMediaPlayer() {
        mediaPlayer?.let { mp ->
            try {
                if (mp.isPlaying) mp.stop()
            } catch (_: Exception) {}
            mp.release()
        }
        mediaPlayer = null
    }

    private fun authenticateBiometric(reason: String, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            try {
                val prompt = BiometricPrompt.Builder(this)
                    .setTitle("VoxBar Vault")
                    .setDescription(reason)
                    .setNegativeButton("Use Passcode", mainExecutor) { _, _ ->
                        result.success(mapOf("authenticated" to false, "message" to "User chose passcode."))
                    }
                    .build()
                prompt.authenticate(
                    CancellationSignal(),
                    mainExecutor,
                    object : BiometricPrompt.AuthenticationCallback() {
                        override fun onAuthenticationSucceeded(res: BiometricPrompt.AuthenticationResult?) {
                            result.success(mapOf("authenticated" to true, "message" to "Biometric verified."))
                        }

                        override fun onAuthenticationError(errorCode: Int, errString: CharSequence?) {
                            result.success(mapOf("authenticated" to false, "message" to (errString?.toString() ?: "Cancelled")))
                        }
                    }
                )
                return
            } catch (_: Exception) {
                // Fall through to Keyguard check.
            }
        }
        val km = getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
        val secure = km?.isDeviceSecure ?: false
        result.success(
            mapOf(
                "authenticated" to false,
                "message" to if (secure) "Enter your VoxBar passphrase." else "No device biometric enrolled."
            )
        )
    }

    private fun listAudioDevices(): List<Map<String, Any>> {
        val list = mutableListOf<Map<String, Any>>()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            val am = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            val inputs = am?.getDevices(AudioManager.GET_DEVICES_INPUTS) ?: emptyArray()
            inputs.forEachIndexed { idx, dev ->
                val label = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                    "${dev.productName} (${deviceTypeLabel(dev.type)})"
                } else {
                    deviceTypeLabel(dev.type)
                }
                list.add(
                    mapOf(
                        "id" to dev.id.toString(),
                        "name" to label,
                        "kind" to "mic",
                        "isDefault" to (idx == 0)
                    )
                )
            }
        }
        if (list.isEmpty()) {
            list.add(
                mapOf(
                    "id" to "default-mic",
                    "name" to "Built-in Microphone",
                    "kind" to "mic",
                    "isDefault" to true
                )
            )
        }
        return list
    }

    private fun deviceTypeLabel(type: Int): String = when (type) {
        AudioDeviceInfo.TYPE_BUILTIN_MIC -> "Built-in Mic"
        AudioDeviceInfo.TYPE_WIRED_HEADSET -> "Wired Headset"
        AudioDeviceInfo.TYPE_BLUETOOTH_SCO -> "Bluetooth Mic"
        AudioDeviceInfo.TYPE_USB_DEVICE, AudioDeviceInfo.TYPE_USB_HEADSET -> "USB Mic"
        else -> "Audio Input"
    }

    private fun startAudioCapture(outputPath: String): Boolean {
        stopAudioCapture()
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO)
            != PackageManager.PERMISSION_GRANTED
        ) {
            ActivityCompat.requestPermissions(
                this,
                arrayOf(Manifest.permission.RECORD_AUDIO),
                1001
            )
            return false
        }

        val sampleRate = 16000
        val channelConfig = AudioFormat.CHANNEL_IN_MONO
        val encoding = AudioFormat.ENCODING_PCM_16BIT
        val minBuf = AudioRecord.getMinBufferSize(sampleRate, channelConfig, encoding)
            .coerceAtLeast(3200)

        val recorder = AudioRecord(
            MediaRecorder.AudioSource.VOICE_RECOGNITION,
            sampleRate,
            channelConfig,
            encoding,
            minBuf * 2
        )
        if (recorder.state != AudioRecord.STATE_INITIALIZED) {
            recorder.release()
            return false
        }

        currentOutputPath = outputPath
        isRecording.set(true)
        isPaused.set(false)
        recorder.startRecording()

        captureThread = Thread {
            val outFile = File(outputPath)
            outFile.parentFile?.mkdirs()
            val raf = RandomAccessFile(outFile, "rw")
            raf.setLength(0)
            writeWavHeader(raf, sampleRate, 1, 16, 0)
            var totalBytes = 0
            val buffer = ShortArray(1600) // 100ms at 16kHz
            try {
                while (isRecording.get()) {
                    val read = recorder.read(buffer, 0, buffer.size)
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

                        val sink = pcmSink
                        if (sink != null) {
                            val payload = mapOf(
                                "channel" to "mic",
                                "sampleRate" to sampleRate,
                                "rms" to rms,
                                "timestampMs" to System.currentTimeMillis(),
                                "pcm16" to bytes
                            )
                            mainHandler.post { sink.success(payload) }
                        }
                    } else if (!active) {
                        currentLevel = 0.0
                        Thread.sleep(40)
                    }
                }
            } finally {
                writeWavHeader(raf, sampleRate, 1, 16, totalBytes)
                raf.close()
                recorder.stop()
                recorder.release()
                currentLevel = 0.0
            }
        }.also { it.start() }

        return true
    }

    private fun stopAudioCapture(): String {
        isRecording.set(false)
        captureThread?.join(1500)
        captureThread = null
        currentLevel = 0.0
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

    override fun onDestroy() {
        stopMediaPlayer()
        stopAudioCapture()
        stopService(Intent(this, VoxBarRecordingService::class.java))
        super.onDestroy()
    }
}


