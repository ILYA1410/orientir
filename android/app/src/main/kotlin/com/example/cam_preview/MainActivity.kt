package com.example.cam_preview

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var visible = false
    private var flutterReady = false
    private var pendingWake = false
    private var permissionResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "orientir/wake")
        WakeListenerService.onWake = {
            (visible && flutterReady).also { if (it) channel?.invokeMethod("wake", null) }
        }
        WakeListenerService.onState = { channel?.invokeMethod("state", state()) }
        channel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "ready" -> {
                    flutterReady = true
                    acceptIntent(intent)
                    result.success(state())
                }
                "enable" -> enable(result)
                "disable" -> {
                    stopService(Intent(this, WakeListenerService::class.java))
                    result.success(null)
                }
                "pause" -> {
                    WakeListenerService.instance?.pauseCapture(call.arguments == true)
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

    private fun enable(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < 26) {
            result.error("version", "Голосовая активация доступна с Android 8.", null)
            return
        }
        val needed = buildList {
            add(Manifest.permission.RECORD_AUDIO)
            if (Build.VERSION.SDK_INT >= 33) add(Manifest.permission.POST_NOTIFICATIONS)
        }.filter { checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }
        if (needed.isEmpty()) startListener(result) else if (permissionResult == null) {
            permissionResult = result
            requestPermissions(needed.toTypedArray(), 4180)
        } else result.error("permission", "Дождитесь ответа на запрос разрешений.", null)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grants: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grants)
        if (requestCode != 4180) return
        val result = permissionResult ?: return
        permissionResult = null
        if (grants.isNotEmpty() && grants.all { it == PackageManager.PERMISSION_GRANTED }) startListener(result)
        else result.error("permission", "Разрешите микрофон и уведомления в настройках Android.", null)
    }

    private fun startListener(result: MethodChannel.Result) {
        try {
            startForegroundService(Intent(this, WakeListenerService::class.java))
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
        acceptIntent(intent)
    }

    override fun onPause() {
        visible = false
        super.onPause()
    }

    override fun onDestroy() {
        WakeListenerService.onWake = null
        WakeListenerService.onState = null
        channel?.setMethodCallHandler(null)
        super.onDestroy()
    }
}
