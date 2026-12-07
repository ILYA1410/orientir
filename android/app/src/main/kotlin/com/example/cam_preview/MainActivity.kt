package com.example.cam_preview

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import com.konovalov.vad.webrtc.VadWebRTC
import com.konovalov.vad.webrtc.config.FrameSize
import com.konovalov.vad.webrtc.config.Mode
import com.konovalov.vad.webrtc.config.SampleRate

class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var visible = false
    private var flutterReady = false
    private var pendingWake = false
    private var permissionResult: MethodChannel.Result? = null
    private var permissionLive = false
    private var deferredEnable: Pair<MethodChannel.Result, Boolean>? = null
    private val feedback by lazy { InspectFeedback(this) }
    private var vad: VadWebRTC? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "orientir/wake")
        WakeListenerService.onWake = {
            ((visible || WakeListenerService.instance?.live == true) && flutterReady)
                .also { if (it) channel?.invokeMethod("wake", null) }
        }
        WakeListenerService.onInterrupt = { channel?.invokeMethod("interruptSpeech", null) }
        WakeListenerService.onState = {
            channel?.invokeMethod("liveState", WakeListenerService.instance?.live == true)
            channel?.invokeMethod("state", state())
        }
        WakeListenerService.onFailure = { message ->
            channel?.invokeMethod("error", message)
        }
        channel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "ready" -> {
                    flutterReady = true
                    acceptIntent(intent)
                    channel?.invokeMethod("liveState", WakeListenerService.instance?.live == true)
                    result.success(state())
                }
                "enable" -> enable(result, false)
                "enableLive" -> enable(result, true)
                "livePhoto" -> {
                    val listener = WakeListenerService.instance
                    if (listener?.live == true) listener.takeLivePhoto(result)
                    else result.error("live", "Live остановлен.", null)
                }
                "livePreparePhoto" -> {
                    WakeListenerService.instance?.prepareLivePhoto()
                    result.success(null)
                }
                "liveCancelPreparation" -> {
                    WakeListenerService.instance?.cancelLivePreparation()
                    result.success(null)
                }
                "speaking" -> {
                    WakeListenerService.instance?.setSpeaking(call.arguments == true)
                    result.success(null)
                }
                "liveFallback" -> {
                    WakeListenerService.instance?.showLiveFallback(
                        call.arguments as? String ?: "Откройте приложение, чтобы продолжить."
                    )
                    result.success(null)
                }
                "disable" -> {
                    stopService(Intent(this, WakeListenerService::class.java))
                    result.success(null)
                }
                "pause" -> {
                    val listener = WakeListenerService.instance
                    if (listener == null) result.success(null)
                    else listener.pauseCapture(call.arguments == true) { result.success(null) }
                }
                "feedback" -> {
                    feedback.play(call.arguments as String) { result.success(null) }
                }
                "feedbackIdle" -> feedback.whenIdle { result.success(null) }
                "feedbackInterrupt" -> {
                    feedback.close()
                    result.success(null)
                }
                "vadStart" -> {
                    try {
                        closeVad()
                        vad = VadWebRTC(SampleRate.SAMPLE_RATE_16K, FrameSize.FRAME_SIZE_320,
                            Mode.VERY_AGGRESSIVE)
                        result.success(null)
                    } catch (_: Exception) {
                        result.error("vad", "Не удалось запустить определение речи.", null)
                    } catch (_: LinkageError) {
                        result.error("vad", "Не удалось загрузить определение речи.", null)
                    }
                }
                "vadFrames" -> {
                    val audio = call.arguments as ByteArray
                    val classifier = vad
                    if (classifier == null || audio.size % 640 != 0 || audio.size > 64_000) {
                        result.error("vad", "Запись прервана.", null)
                    } else {
                        val decisions = ByteArray(audio.size / 640)
                        val frame = ByteArray(640)
                        for (index in decisions.indices) {
                            audio.copyInto(frame, 0, index * 640, (index + 1) * 640)
                            decisions[index] = if (classifier.isSpeech(frame)) 1 else 0
                        }
                        result.success(decisions)
                    }
                }
                "vadStop" -> {
                    closeVad()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun state() = when {
        WakeListenerService.instance?.ready == true -> "listening"
        WakeListenerService.instance != null -> "starting"
        else -> "off"
    }

    private fun enable(result: MethodChannel.Result, live: Boolean) {
        if (Build.VERSION.SDK_INT < 26) {
            result.error("version", "Голосовая активация доступна с Android 8.", null)
            return
        }
        if (!visible || (live && Build.VERSION.SDK_INT < 30)) {
            result.error("unavailable", "Для запуска Live откройте приложение на Android 11 или новее.", null)
            return
        }
        val needed = buildList {
            add(Manifest.permission.RECORD_AUDIO)
            if (Build.VERSION.SDK_INT >= 33) add(Manifest.permission.POST_NOTIFICATIONS)
            if (live) add(Manifest.permission.CAMERA)
        }.filter { checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }
        if (needed.isEmpty()) startListener(result, live) else if (permissionResult == null) {
            permissionResult = result
            permissionLive = live
            requestPermissions(needed.toTypedArray(), 4180)
        } else result.error("permission", "Дождитесь ответа на запрос разрешений.", null)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grants: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grants)
        if (requestCode != 4180) return
        val result = permissionResult ?: return
        permissionResult = null
        if (grants.isNotEmpty() && grants.all { it == PackageManager.PERMISSION_GRANTED }) {
            if (visible) startListener(result, permissionLive)
            else deferredEnable = result to permissionLive
        } else {
            val denied = permissions.zip(grants.toList()).firstOrNull {
                it.second != PackageManager.PERMISSION_GRANTED
            }?.first
            val reason = when (denied) {
                Manifest.permission.CAMERA -> "разрешите доступ к камере"
                Manifest.permission.POST_NOTIFICATIONS -> "разрешите уведомления"
                else -> "разрешите доступ к микрофону"
            }
            result.error("permission", "В настройках Android $reason.", null)
        }
    }

    private fun startListener(result: MethodChannel.Result, live: Boolean) {
        try {
            check(visible)
            val intent = Intent(this, WakeListenerService::class.java)
            if (live) intent.action = WakeListenerService.START_LIVE
            startForegroundService(intent)
            result.success(null)
        } catch (_: Exception) {
            result.error("unavailable", "Не удалось включить голосовую активацию.", null)
        }
    }

    private fun acceptIntent(value: Intent?) {
        if (value?.action == WakeListenerService.WAKE) {
            value.action = null
            pendingWake = true
        }
        if (visible && flutterReady && pendingWake) {
            pendingWake = false
            channel?.invokeMethod("wake", null)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        acceptIntent(intent)
    }

    override fun onResume() {
        super.onResume()
        visible = true
        WakeListenerService.activityVisible = true
        WakeListenerService.instance?.setVisible(true)
        deferredEnable?.let { (result, live) -> startListener(result, live) }
        deferredEnable = null
        acceptIntent(intent)
    }

    override fun onPause() {
        visible = false
        WakeListenerService.activityVisible = false
        WakeListenerService.instance?.setVisible(false)
        super.onPause()
    }

    override fun onDestroy() {
        stopService(Intent(this, WakeListenerService::class.java))
        WakeListenerService.onWake = null
        WakeListenerService.onInterrupt = null
        WakeListenerService.onState = null
        WakeListenerService.onFailure = null
        deferredEnable?.first?.error("unavailable", "Приложение закрыто.", null)
        deferredEnable = null
        closeVad()
        feedback.close()
        channel?.setMethodCallHandler(null)
        super.onDestroy()
    }

    private fun closeVad() {
        vad?.close()
        vad = null
    }
}
