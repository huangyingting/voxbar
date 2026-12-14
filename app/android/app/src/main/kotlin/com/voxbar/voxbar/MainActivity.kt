package com.voxbar.voxbar

import android.Manifest
import android.app.Activity
import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.hardware.biometrics.BiometricPrompt
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioPlaybackCaptureConfiguration
import android.media.AudioRecord
import android.media.MediaPlayer
import android.media.MediaRecorder
import android.media.PlaybackParams
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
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
import java.security.KeyStore
import java.util.concurrent.atomic.AtomicBoolean
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import kotlin.math.min
import kotlin.math.sqrt

class MainActivity : FlutterActivity() {
    companion object {
        const val ACTION_QUICK_RECORD = "com.voxbar.voxbar.ACTION_QUICK_RECORD"
        const val ACTION_STOP_RECORDING = "com.voxbar.voxbar.ACTION_STOP_RECORDING"
        const val ACTION_TOGGLE_PAUSE = "com.voxbar.voxbar.ACTION_TOGGLE_PAUSE"

        /** Debug builds only: the next microphone read fails, as when the
         *  input goes away, to test that the recording recovers. */
        const val ACTION_DEBUG_DROP_MIC = "com.voxbar.voxbar.ACTION_DEBUG_DROP_MIC"
        private const val REQ_PICK_FILE = 4101
        private const val REQ_MEDIA_PROJECTION = 4102
        private const val KEYSTORE_ALIAS = "voxbar_master_aes_gcm"
        private const val PREFS_SECRETS = "voxbar_secure_secrets"
    }

    private val channelName = "com.voxbar.app/audio_capture"
    private val pcmChannelName = "com.voxbar.app/audio_pcm"
    private val playbackChannelName = "com.voxbar.app/audio_playback"
    private val backgroundChannelName = "com.voxbar.app/background_capture"
    private val securityChannelName = "com.voxbar.app/security"
    private val mainHandler = Handler(Looper.getMainLooper())
    private val isRecording = AtomicBoolean(false)
    private val isPaused = AtomicBoolean(false)
    private val dropMicOnce = AtomicBoolean(false)
    private val isMicMuted = AtomicBoolean(false)
    private val micEnabled = AtomicBoolean(true)
    @Volatile private var currentLevel: Double = 0.0
    @Volatile private var currentSystemLevel: Double = 0.0
    @Volatile private var currentOutputPath: String = ""
    @Volatile private var pcmSink: EventChannel.EventSink? = null
    @Volatile private var pendingQuickAction: Map<String, Any>? = null
    private var captureThread: Thread? = null
    private var systemCaptureThread: Thread? = null
    private var mediaPlayer: MediaPlayer? = null
    private var mediaProjection: MediaProjection? = null
    private var pendingPickFileResult: MethodChannel.Result? = null
    private var pendingProjectionResult: MethodChannel.Result? = null

    // Screen-capture consent, redeemed for a MediaProjection only once the
    // recording service runs as a mediaProjection foreground service
    // (Android 14 rejects getMediaProjection() before that).
    private var projectionGrantCode = 0
    private var projectionGrant: Intent? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        handleIncomingIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIncomingIntent(intent)
    }

    private fun handleIncomingIntent(intent: Intent?) {
        if (intent == null) return
        when (intent.action) {
            ACTION_QUICK_RECORD -> {
                pendingQuickAction = mapOf("action" to "quick_record")
                return
            }
            // The recording notification's buttons.
            ACTION_STOP_RECORDING -> {
                pendingQuickAction = mapOf("action" to "stop_recording")
                return
            }
            ACTION_DEBUG_DROP_MIC -> {
                if (applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE != 0) {
                    dropMicOnce.set(true)
                }
                return
            }
            ACTION_TOGGLE_PAUSE -> {
                pendingQuickAction = mapOf("action" to "toggle_pause")
                return
            }
        }
        if (intent.action == Intent.ACTION_SEND) {
            val streamUri = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableExtra(Intent.EXTRA_STREAM)
            }
            if (streamUri != null) {
                val copied = copyUriToDirectory(streamUri, File(filesDir, "shared_inbox"))
                if (copied != null) {
                    pendingQuickAction = mapOf(
                        "action" to "import_shared_file",
                        "filePath" to copied.absolutePath
                    )
                }
            } else {
                val sharedText = intent.getStringExtra(Intent.EXTRA_TEXT)
                if (!sharedText.isNullOrBlank()) {
                    pendingQuickAction = mapOf(
                        "action" to "import_shared_text",
                        "text" to sharedText
                    )
                }
            }
        }
    }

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
                        // First recording: ask for the microphone, and start
                        // once the user answers.
                        if (ContextCompat.checkSelfPermission(
                                this, Manifest.permission.RECORD_AUDIO
                            ) != PackageManager.PERMISSION_GRANTED
                        ) {
                            pendingCapture?.second?.success(
                                mapOf("ok" to false, "reason" to "superseded")
                            )
                            pendingCapture = outputPath to result
                            ActivityCompat.requestPermissions(
                                this,
                                arrayOf(Manifest.permission.RECORD_AUDIO),
                                micPermissionRequest
                            )
                        } else {
                            replyCapture(result, startAudioCapture(outputPath))
                        }
                    }
                    "requestMicPermission" -> {
                        if (ContextCompat.checkSelfPermission(
                                this, Manifest.permission.RECORD_AUDIO
                            ) == PackageManager.PERMISSION_GRANTED
                        ) {
                            result.success(mapOf("granted" to true))
                        } else {
                            pendingPermission?.success(mapOf("granted" to false, "canAsk" to true))
                            pendingPermission = result
                            ActivityCompat.requestPermissions(
                                this,
                                arrayOf(Manifest.permission.RECORD_AUDIO),
                                micPermissionRequest
                            )
                        }
                    }
                    "openAppSettings" -> {
                        startActivity(
                            Intent(
                                android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                android.net.Uri.fromParts("package", packageName, null)
                            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        )
                        result.success(true)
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
                        result.success(mapOf("mic" to currentLevel, "system" to currentSystemLevel))
                    }
                    "setMicMuted" -> {
                        val muted = call.argument<Boolean>("muted") ?: false
                        isMicMuted.set(muted)
                        if (muted) currentLevel = 0.0
                        result.success(muted)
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
                            putExtra(VoxBarRecordingService.EXTRA_BODY, call.argument<String>("body"))
                            putExtra(VoxBarRecordingService.EXTRA_PAUSE_LABEL, call.argument<String>("pauseLabel"))
                            putExtra(VoxBarRecordingService.EXTRA_STOP_LABEL, call.argument<String>("stopLabel"))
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
                    "pickLocalFile" -> {
                        pendingPickFileResult?.success(null)
                        pendingPickFileResult = result
                        val pickIntent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                        }
                        @Suppress("DEPRECATION")
                        startActivityForResult(pickIntent, REQ_PICK_FILE)
                    }
                    "requestMediaProjection" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                            val mpm = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as? MediaProjectionManager
                            if (mpm != null) {
                                pendingProjectionResult?.success(false)
                                pendingProjectionResult = result
                                @Suppress("DEPRECATION")
                                startActivityForResult(mpm.createScreenCaptureIntent(), REQ_MEDIA_PROJECTION)
                            } else {
                                result.success(false)
                            }
                        } else {
                            result.success(false)
                        }
                    }
                    "consumePendingQuickAction" -> {
                        val act = pendingQuickAction
                        pendingQuickAction = null
                        result.success(act)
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
                    "saveSecureSecret" -> {
                        val key = call.argument<String>("key") ?: ""
                        val value = call.argument<String>("value") ?: ""
                        result.success(saveKeystoreSecret(key, value))
                    }
                    "readSecureSecret" -> {
                        val key = call.argument<String>("key") ?: ""
                        result.success(readKeystoreSecret(key))
                    }
                    "deleteSecureSecret" -> {
                        val key = call.argument<String>("key") ?: ""
                        result.success(deleteKeystoreSecret(key))
                    }
                    else -> result.notImplemented()
                }
            }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_PICK_FILE) {
            val cb = pendingPickFileResult
            pendingPickFileResult = null
            if (resultCode == Activity.RESULT_OK && data?.data != null) {
                val copied = copyUriToDirectory(data.data!!, File(cacheDir, "picked_files"))
                cb?.success(copied?.absolutePath)
            } else {
                cb?.success(null)
            }
        } else if (requestCode == REQ_MEDIA_PROJECTION) {
            val cb = pendingProjectionResult
            pendingProjectionResult = null
            if (resultCode == Activity.RESULT_OK && data != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                projectionGrantCode = resultCode
                projectionGrant = data
                cb?.success(true)
            } else {
                cb?.success(false)
            }
        }
    }

    private fun copyUriToDirectory(uri: Uri, targetDir: File): File? {
        return try {
            targetDir.mkdirs()
            var displayName = "voxbar_${System.currentTimeMillis()}"
            contentResolver.query(uri, null, null, null, null)?.use { cursor ->
                val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (idx >= 0 && cursor.moveToFirst()) {
                    val name = cursor.getString(idx)
                    if (!name.isNullOrBlank()) displayName = name
                }
            }
            val rawSafe = displayName.replace(Regex("[^a-zA-Z0-9._\\-\\u4e00-\\u9fff]"), "_")
            val safe = if (rawSafe.isBlank() || rawSafe == "." || rawSafe == "..") {
                "voxbar_${System.currentTimeMillis()}"
            } else {
                rawSafe
            }
            var dest = File(targetDir, safe)
            if (dest.exists()) {
                dest = File(targetDir, "${System.currentTimeMillis()}_$safe")
            }
            contentResolver.openInputStream(uri)?.use { input ->
                dest.outputStream().use { output -> input.copyTo(output) }
            }
            dest
        } catch (_: Exception) {
            null
        }
    }

    private fun getOrCreateAesKey(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val existing = ks.getKey(KEYSTORE_ALIAS, null) as? SecretKey
        if (existing != null) return existing
        val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        val spec = KeyGenParameterSpec.Builder(
            KEYSTORE_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build()
        gen.init(spec)
        return gen.generateKey()
    }

    private fun saveKeystoreSecret(key: String, value: String): Boolean {
        if (key.isBlank()) return false
        return try {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, getOrCreateAesKey())
            val iv = cipher.iv
            val ct = cipher.doFinal(value.toByteArray(Charsets.UTF_8))
            val combined = ByteArray(iv.size + ct.size)
            System.arraycopy(iv, 0, combined, 0, iv.size)
            System.arraycopy(ct, 0, combined, iv.size, ct.size)
            val encoded = Base64.encodeToString(combined, Base64.NO_WRAP)
            getSharedPreferences(PREFS_SECRETS, Context.MODE_PRIVATE)
                .edit()
                .putString(key, encoded)
                .apply()
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun readKeystoreSecret(key: String): String? {
        if (key.isBlank()) return null
        return try {
            val encoded = getSharedPreferences(PREFS_SECRETS, Context.MODE_PRIVATE)
                .getString(key, null) ?: return null
            val combined = Base64.decode(encoded, Base64.NO_WRAP)
            if (combined.size <= 12) return null
            val iv = combined.copyOfRange(0, 12)
            val ct = combined.copyOfRange(12, combined.size)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, getOrCreateAesKey(), GCMParameterSpec(128, iv))
            String(cipher.doFinal(ct), Charsets.UTF_8)
        } catch (_: Exception) {
            null
        }
    }

    private fun deleteKeystoreSecret(key: String): Boolean {
        if (key.isBlank()) return false
        getSharedPreferences(PREFS_SECRETS, Context.MODE_PRIVATE)
            .edit()
            .remove(key)
            .apply()
        return true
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
                        result.success(
                            mapOf(
                                "authenticated" to false,
                                "available" to true,
                                "method" to "android-biometric",
                                "message" to "User chose passcode."
                            )
                        )
                    }
                    .build()
                prompt.authenticate(
                    CancellationSignal(),
                    mainExecutor,
                    object : BiometricPrompt.AuthenticationCallback() {
                        override fun onAuthenticationSucceeded(res: BiometricPrompt.AuthenticationResult?) {
                            result.success(
                                mapOf(
                                    "authenticated" to true,
                                    "available" to true,
                                    "method" to "android-biometric",
                                    "message" to "Biometric verified."
                                )
                            )
                        }

                        override fun onAuthenticationError(errorCode: Int, errString: CharSequence?) {
                            result.success(
                                mapOf(
                                    "authenticated" to false,
                                    "available" to true,
                                    "method" to "android-biometric",
                                    "message" to (errString?.toString() ?: "Cancelled")
                                )
                            )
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
                "available" to false,
                "method" to "pin-only",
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

    private val micPermissionRequest = 1001

    /// A startCapture waiting for the microphone permission dialog.
    private var pendingCapture: Pair<String, MethodChannel.Result>? = null

    /// A requestMicPermission waiting for the dialog.
    private var pendingPermission: MethodChannel.Result? = null

    private fun replyCapture(result: MethodChannel.Result, started: Boolean) {
        result.success(
            mapOf(
                "ok" to started,
                "filePath" to currentOutputPath,
                "engine" to "Android AudioRecord (16kHz PCM)"
            )
        )
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != micPermissionRequest) return
        val granted = grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED
        // False once Android stops asking: only Settings can grant it.
        val canAsk = ActivityCompat.shouldShowRequestPermissionRationale(
            this, Manifest.permission.RECORD_AUDIO
        )
        pendingPermission?.let {
            pendingPermission = null
            it.success(mapOf("granted" to granted, "canAsk" to canAsk))
        }
        val (outputPath, result) = pendingCapture ?: return
        pendingCapture = null
        if (granted) {
            replyCapture(result, startAudioCapture(outputPath))
        } else {
            result.success(
                mapOf(
                    "ok" to false,
                    "reason" to "permission_denied",
                    "canAsk" to canAsk
                )
            )
        }
    }

    private fun startAudioCapture(outputPath: String): Boolean {
        stopAudioCapture()
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO)
            != PackageManager.PERMISSION_GRANTED
        ) {
            return false
        }

        val sampleRate = 16000
        val channelConfig = AudioFormat.CHANNEL_IN_MONO
        val encoding = AudioFormat.ENCODING_PCM_16BIT
        val minBuf = AudioRecord.getMinBufferSize(sampleRate, channelConfig, encoding)
            .coerceAtLeast(3200)

        fun openRecorder(): AudioRecord? {
            val r = try {
                AudioRecord(
                    MediaRecorder.AudioSource.VOICE_RECOGNITION,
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
            return r
        }

        val first = openRecorder() ?: return false

        currentOutputPath = outputPath
        isRecording.set(true)
        isPaused.set(false)
        first.startRecording()
        registerInputDeviceWatch()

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
        val mpm = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as? MediaProjectionManager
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
                            val sink = pcmSink
                            if (sink != null) {
                                val payload = mapOf(
                                    "channel" to "system",
                                    "sampleRate" to sampleRate,
                                    "rms" to rms,
                                    "timestampMs" to System.currentTimeMillis(),
                                    "pcm16" to byteBuf.array()
                                )
                                mainHandler.post { sink.success(payload) }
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
        val am = getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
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
        (getSystemService(Context.AUDIO_SERVICE) as? AudioManager)
            ?.unregisterAudioDeviceCallback(watch)
        inputDeviceWatch = null
    }

    private fun stopAudioCapture(): String {
        isRecording.set(false)
        unregisterInputDeviceWatch()
        captureThread?.join(1500)
        captureThread = null
        systemCaptureThread?.join(1500)
        systemCaptureThread = null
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

    override fun onDestroy() {
        pendingPickFileResult?.success(null)
        pendingPickFileResult = null
        pendingProjectionResult?.success(false)
        pendingProjectionResult = null
        stopMediaPlayer()
        stopAudioCapture()
        try {
            mediaProjection?.stop()
        } catch (_: Exception) {}
        mediaProjection = null
        stopService(Intent(this, VoxBarRecordingService::class.java))
        super.onDestroy()
    }
}


