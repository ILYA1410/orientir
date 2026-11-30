package com.example.cam_preview

import android.app.*
import android.content.Intent
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.SystemClock
import org.json.JSONObject
import org.vosk.Model
import org.vosk.Recognizer
import java.io.File
import java.util.zip.ZipInputStream

class WakeListenerService : Service() {
    companion object {
        const val WAKE = "app.orientir.local.WAKE"
        private const val STOP = "app.orientir.local.STOP_WAKE"
        private const val SERVICE_CHANNEL = "orientir_wake"
        private const val WAKE_CHANNEL = "orientir_activation"
        private const val PHRASE = "ориентир слушай"
        private const val RATE = 16000
        var instance: WakeListenerService? = null
            private set
        var onWake: (() -> Boolean)? = null
        var onState: (() -> Unit)? = null
    }

    private val ui = Handler(Looper.getMainLooper())
    private val lock = Any()
    @Volatile private var running = true
    @Volatile private var paused = false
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
        val stop = PendingIntent.getService(
            this, 0, Intent(this, WakeListenerService::class.java).setAction(STOP),
            PendingIntent.FLAG_IMMUTABLE
        )
        startForeground(4180, Notification.Builder(this, SERVICE_CHANNEL)
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setContentTitle("Ориентир слушает ключевую фразу")
            .setContentText("Скажите «Ориентир, слушай»")
            .setContentIntent(openApp(null, 0))
            .setOngoing(true)
            .addAction(Notification.Action.Builder(null, "Выключить", stop).build())
            .build())
        onState?.invoke()
        Thread(::listen, "OrientirWake").start()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == STOP) stopSelf()
        return START_NOT_STICKY
    }

    fun pauseCapture(value: Boolean) = synchronized(lock) {
        paused = value
        if (value) stopRecording()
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
        if (running && !paused && onWake?.invoke() != true) {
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
                            if (!running || paused) null else AudioRecord(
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
                            if (!ready) {
                                ready = true
                                ui.post { onState?.invoke() }
                            }
                            while (running && !paused) {
                                val count = capture.read(buffer, 0, buffer.size)
                                if (count <= 0) {
                                    if (running && !paused) error("Microphone capture stopped")
                                    break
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
                            }
                            recognizer.reset()
                        }
                    }
                }
            }
        } catch (error: Exception) {
            android.util.Log.w("OrientirWake", "Wake listener stopped", error)
        } catch (error: LinkageError) {
            android.util.Log.w("OrientirWake", "Wake listener could not load its native library", error)
        } finally {
            ui.post { if (running) stopSelf() }
        }
    }
}
