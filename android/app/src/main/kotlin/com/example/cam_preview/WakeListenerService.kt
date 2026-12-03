package com.example.cam_preview

import android.app.*
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.SystemClock
import android.os.Build
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import org.vosk.Model
import org.vosk.Recognizer
import java.io.File
import java.util.zip.ZipInputStream

class WakeListenerService : Service() {
    companion object {
        const val WAKE = "app.orientir.local.WAKE"
        const val START_LIVE = "app.orientir.local.START_LIVE"
        private const val STOP = "app.orientir.local.STOP_WAKE"
        private const val INTERRUPT = "app.orientir.local.INTERRUPT_REPLY"
        private const val SERVICE_CHANNEL = "orientir_wake"
        private const val WAKE_CHANNEL = "orientir_activation"
        private const val PHRASE = "ориентир слушай"
        private const val RATE = 16000
        var instance: WakeListenerService? = null
            private set
        var onWake: (() -> Boolean)? = null
        var onInterrupt: (() -> Unit)? = null
        var onState: (() -> Unit)? = null
        var onFailure: ((String) -> Unit)? = null
        var activityVisible = false
    }

    private val ui = Handler(Looper.getMainLooper())
    private val lock = Any()
    @Volatile private var running = true
    @Volatile private var paused = false
    @Volatile private var visible = activityVisible
    @Volatile var live = false
        private set
    @Volatile private var needsApp = false
    private var started = false
    private var speaking = false
    private var restartOnReturn = false
    private val camera by lazy { LiveStillCamera(this) }
    private val released = mutableListOf<() -> Unit>()
    @Volatile var ready = false
        private set
    private var input: AudioRecord? = null
    private val notices get() = getSystemService(NotificationManager::class.java)

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        instance = this
        notices.createNotificationChannel(
            NotificationChannel(SERVICE_CHANNEL, "Голосовая активация", NotificationManager.IMPORTANCE_LOW)
        )
        notices.createNotificationChannel(
            NotificationChannel(WAKE_CHANNEL, "Обнаружена ключевая фраза", NotificationManager.IMPORTANCE_HIGH)
        )
    }

    private fun notification(message: String? = null): Notification {
        val stop = PendingIntent.getService(
            this, 0, Intent(this, WakeListenerService::class.java).setAction(STOP),
            PendingIntent.FLAG_IMMUTABLE
        )
        val open = openApp(null, 0)
        return Notification.Builder(this, SERVICE_CHANNEL)
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setContentTitle(if (live) "Ориентир Live" else "Ориентир слушает ключевую фразу")
            .setContentText(message ?: if (speaking) "Озвучиваю ответ" else "Скажите «Ориентир, слушай»")
            .setContentIntent(open)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .addAction(Notification.Action.Builder(null, "Остановить", stop).build())
            .apply {
                if (live) {
                    if (speaking) {
                        val interrupt = PendingIntent.getService(
                            this@WakeListenerService, 2,
                            Intent(this@WakeListenerService, WakeListenerService::class.java).setAction(INTERRUPT),
                            PendingIntent.FLAG_IMMUTABLE
                        )
                        addAction(Notification.Action.Builder(null, "Прервать ответ", interrupt).build())
                    }
                    addAction(Notification.Action.Builder(null, "Открыть Ориентир", open).build())
                }
            }
            .build()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == STOP) {
            stopSelf()
            return START_NOT_STICKY
        }
        if (intent?.action == INTERRUPT) {
            if (live && speaking) onInterrupt?.invoke()
            return START_NOT_STICKY
        }
        live = live || intent?.action == START_LIVE
        try {
            if (Build.VERSION.SDK_INT >= 30) {
                val type = ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE or
                    (if (live) ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA else 0)
                startForeground(4180, notification(), type)
            } else {
                startForeground(4180, notification())
            }
        } catch (_: RuntimeException) {
            if (started) {
                live = false
                onState?.invoke()
            } else {
                stopSelf()
            }
            if (intent?.action == START_LIVE) {
                onFailure?.invoke("Android не разрешил запустить Live. Проверьте разрешения камеры и микрофона.")
            } else {
                onFailure?.invoke("Не удалось запустить детектор ключевой фразы.")
            }
            return START_NOT_STICKY
        }
        onState?.invoke()
        if (!started) {
            started = true
            Thread(::listen, "OrientirWake").start()
        }
        return START_NOT_STICKY
    }

    fun takeLivePhoto(result: MethodChannel.Result) {
        camera.take { bytes ->
            if (bytes != null) {
                result.success(bytes)
            } else {
                val message = "Камера под блокировкой недоступна. Откройте Ориентир из уведомления."
                showLiveFallback(message)
                result.error("live_camera", message, null)
            }
        }
    }

    fun prepareLivePhoto() {
        if (live && !visible && !needsApp) camera.prepare()
    }

    fun cancelLivePreparation() {
        if (live) camera.cancelPreparation()
    }

    fun setSpeaking(value: Boolean) {
        if (speaking == value) return
        speaking = value
        if (live && !needsApp) notices.notify(4180, notification())
    }

    fun showLiveFallback(message: String) = synchronized(lock) {
        if (!live || visible || !running || needsApp) return@synchronized
        needsApp = true
        stopRecording()
        notices.notify(4180, notification(message))
    }

    private fun canListen() = running && !paused && (visible || (live && !needsApp))

    fun pauseCapture(value: Boolean, done: () -> Unit) = synchronized(lock) {
        paused = value
        if (value && input != null) {
            released.add(done)
            stopRecording()
        } else {
            done()
        }
    }

    fun setVisible(value: Boolean) = synchronized(lock) {
        visible = value
        if (value && live) camera.cancelPreparation()
        if (!value && !live) stopRecording()
        if (value && needsApp) {
            needsApp = false
            notices.notify(4180, notification())
        }
        if (value && restartOnReturn) {
            restartOnReturn = false
            Thread(::listen, "OrientirWake").start()
        }
    }

    private fun stopRecording() {
        if (input?.recordingState == AudioRecord.RECORDSTATE_RECORDING) {
            runCatching { input?.stop() }
        }
    }

    override fun onDestroy() {
        synchronized(lock) {
            running = false
            stopRecording()
        }
        instance = null
        if (live) camera.cancel()
        notices.cancel(4181)
        onState?.invoke()
        super.onDestroy()
    }

    private fun openApp(action: String?, request: Int) = PendingIntent.getActivity(
        this, request,
        Intent(this, MainActivity::class.java).setAction(action)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
    )

    private fun activation() = ui.post {
        if (canListen() && onWake?.invoke() != true) {
            notices.notify(4181, Notification.Builder(this, WAKE_CHANNEL)
                .setSmallIcon(android.R.drawable.ic_btn_speak_now)
                .setContentTitle("Ориентир услышал вас")
                .setContentText("Нажмите, чтобы открыть помощника")
                .setContentIntent(openApp(WAKE, 1))
                .setAutoCancel(true)
                .build())
        }
    }

    private fun modelPath(): File {
        val installed = File(filesDir, "wake-model-ru-0.22")
        if (File(installed, "am/final.mdl").isFile) return installed
        val staging = File(filesDir, "wake-model-staging")
        staging.deleteRecursively()
        staging.mkdirs()
        ZipInputStream(assets.open("vosk-model-small-ru-0.22.zip")).use { zip ->
            while (true) {
                val entry = zip.nextEntry ?: break
                val relative = entry.name.substringAfter('/', "")
                if (relative.isEmpty()) continue
                val file = File(staging, relative).canonicalFile
                check(file.path.startsWith(staging.canonicalPath + File.separator))
                if (entry.isDirectory) file.mkdirs() else {
                    file.parentFile?.mkdirs()
                    file.outputStream().use { zip.copyTo(it) }
                }
            }
        }
        check(File(staging, "am/final.mdl").isFile)
        installed.deleteRecursively()
        check(staging.renameTo(installed))
        return installed
    }

    private fun listen() {
        try {
            Model(modelPath().path).use { model ->
                Recognizer(model, RATE.toFloat(), """["$PHRASE","[unk]"]""").use { recognizer ->
                    val buffer = ShortArray(RATE / 10)
                    val minimum = AudioRecord.getMinBufferSize(
                        RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
                    check(minimum > 0)
                    var lastWake = -3000L
                    while (running) {
                        val capture = synchronized(lock) {
                            if (!canListen()) null else AudioRecord(
                                MediaRecorder.AudioSource.VOICE_RECOGNITION, RATE,
                                AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT,
                                maxOf(minimum, 4 * buffer.size)
                            ).also { audio ->
                                try { audio.startRecording() } catch (error: Exception) {
                                    audio.release()
                                    throw error
                                }
                                input = audio
                            }
                        }
                        if (capture == null) {
                            Thread.sleep(80)
                            continue
                        }
                        try {
                            while (canListen()) {
                                val count = capture.read(buffer, 0, buffer.size)
                                if (count <= 0) {
                                    if (canListen()) error("Microphone capture stopped")
                                    break
                                }
                                if (!ready) {
                                    ready = true
                                    ui.post { if (running) onState?.invoke() }
                                }
                                if (recognizer.acceptWaveForm(buffer, count)) {
                                    val text = JSONObject(recognizer.result).optString("text")
                                    val time = SystemClock.elapsedRealtime()
                                    if (text == PHRASE && time - lastWake >= 3000) {
                                        lastWake = time
                                        activation()
                                    }
                                }
                            }
                        } finally {
                            synchronized(lock) {
                                stopRecording()
                                capture.release()
                                input = null
                                released.forEach { callback -> ui.post { callback() } }
                                released.clear()
                            }
                            recognizer.reset()
                        }
                    }
                }
            }
        } catch (error: Exception) {
            android.util.Log.w("OrientirWake", "Wake listener stopped", error)
            listenerFailed()
        } catch (error: LinkageError) {
            android.util.Log.w("OrientirWake", "Wake listener could not load its native library", error)
            listenerFailed()
        }
    }

    private fun listenerFailed() = ui.post {
        if (!running) return@post
        ready = false
        if (live && !visible) {
            restartOnReturn = true
            showLiveFallback("Микрофон недоступен. Откройте Ориентир из уведомления.")
            onState?.invoke()
        } else {
            onFailure?.invoke("Детектор ключевой фразы недоступен. Проверьте микрофон.")
            stopSelf()
        }
    }
}
