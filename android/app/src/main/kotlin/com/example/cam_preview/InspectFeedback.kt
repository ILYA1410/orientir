package com.example.cam_preview

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaPlayer
import android.os.Build
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager

internal class InspectFeedback(private val context: Context) {
    private data class Cue(val resource: Int, val pattern: LongArray? = null)
    private data class Playback(val cue: Cue, val done: () -> Unit)

    private val audio = context.getSystemService(AudioManager::class.java)
    private val pending = ArrayDeque<Playback>()
    private val drainCallbacks = mutableListOf<() -> Unit>()
    private var current: Playback? = null
    private var player: MediaPlayer? = null
    // Android TTS uses the media stream. Keep cues on the same volume control.
    private val soundAttributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_MEDIA)
        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
        .build()
    private val notificationAudioAttributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_NOTIFICATION)
        .build()

    fun play(event: String, done: () -> Unit) {
        val cue = when (event) {
            "loaded" -> Cue(R.raw.loaded, longArrayOf(0, 150, 60, 110, 55, 70, 75, 45))
            "failconnect" -> Cue(R.raw.failconnect, longArrayOf(0, 70, 30, 60, 50, 70, 120, 70, 65, 80, 265))
            "success" -> Cue(R.raw.success, longArrayOf(0, 75, 40, 55))
            "ready" -> Cue(R.raw.wake_ready)
            "recording" -> Cue(R.raw.question_recording)
            else -> null
        }
        if (cue == null) {
            done()
            return
        }
        pending.addLast(Playback(cue, done))
        playNext()
    }

    fun whenIdle(done: () -> Unit) {
        if (current == null && pending.isEmpty()) done() else drainCallbacks.add(done)
    }

    private fun playNext() {
        if (current != null) return
        while (pending.isNotEmpty()) {
            val playback = pending.removeFirst()
            current = playback
            val mode = audio.ringerMode
            val started = mode == AudioManager.RINGER_MODE_NORMAL && startSound(playback.cue.resource)
            if (mode != AudioManager.RINGER_MODE_SILENT) {
                playback.cue.pattern?.let { pattern -> runCatching { vibrate(pattern) } }
            }
            if (started) return
            finishPlayback()
        }
        flushDrainCallbacks()
    }

    private fun startSound(resource: Int): Boolean = runCatching {
        val sound = MediaPlayer.create(context, resource, soundAttributes, 0)
            ?: return@runCatching false
        player = sound
        sound.setOnCompletionListener(::soundFinished)
        sound.setOnErrorListener { failed, _, _ ->
            soundFinished(failed)
            true
        }
        sound.start()
        true
    }.getOrDefault(false)

    private fun soundFinished(sound: MediaPlayer) {
        if (player !== sound) return
        finishPlayback()
        playNext()
    }

    private fun finishPlayback() {
        player?.release()
        player = null
        val playback = current
        current = null
        playback?.done?.invoke()
    }

    @Suppress("DEPRECATION")
    private fun vibrate(pattern: LongArray) {
        val vibrator = if (Build.VERSION.SDK_INT >= 31) {
            context.getSystemService(VibratorManager::class.java).defaultVibrator
        } else {
            context.getSystemService(Vibrator::class.java)
        }
        if (!vibrator.hasVibrator()) return
        // State cues follow notification vibration policy, independently of touch haptics.
        when {
            Build.VERSION.SDK_INT >= 33 -> vibrator.vibrate(
                VibrationEffect.createWaveform(pattern, -1),
                VibrationAttributes.createForUsage(VibrationAttributes.USAGE_NOTIFICATION),
            )
            Build.VERSION.SDK_INT >= 26 -> vibrator.vibrate(
                VibrationEffect.createWaveform(pattern, -1),
                notificationAudioAttributes,
            )
            else -> vibrator.vibrate(pattern, -1, notificationAudioAttributes)
        }
    }

    fun close() {
        finishPlayback()
        while (pending.isNotEmpty()) pending.removeFirst().done()
        flushDrainCallbacks()
    }

    private fun flushDrainCallbacks() {
        val callbacks = drainCallbacks.toList()
        drainCallbacks.clear()
        callbacks.forEach { it() }
    }
}
