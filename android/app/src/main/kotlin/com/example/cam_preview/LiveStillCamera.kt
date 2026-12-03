package com.example.cam_preview

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.ImageFormat
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureRequest
import android.media.ImageReader
import android.os.Handler
import android.os.Looper

/** Opens a rear camera for a single JPEG and closes it before returning. */
internal class LiveStillCamera(context: Context) {
    private val cameras = context.getSystemService(CameraManager::class.java)
    private val handler = Handler(Looper.getMainLooper())
    private var active: Shot? = null

    fun prepare() {
        if (active == null) startShot()
    }

    fun take(done: (ByteArray?) -> Unit) {
        val shot = active ?: startShot()
        shot.request(done)
    }

    private fun startShot(): Shot {
        val shot = Shot()
        active = shot
        shot.start()
        return shot
    }

    fun cancel() {
        active?.finish(null)
    }

    fun cancelPreparation() {
        active?.cancelPreparation()
    }

    private inner class Shot {
        private var done: ((ByteArray?) -> Unit)? = null
        private var reader: ImageReader? = null
        private var device: CameraDevice? = null
        private var session: CameraCaptureSession? = null
        private var rotation = 0
        private val timeout = Runnable { finish(null) }

        fun cancelPreparation() {
            if (done == null) finish(null)
        }

        fun request(callback: (ByteArray?) -> Unit) {
            if (active !== this || done != null) {
                callback(null)
                return
            }
            done = callback
            handler.removeCallbacks(timeout)
            handler.postDelayed(timeout, 4500)
            captureIfReady()
        }

        @SuppressLint("MissingPermission")
        fun start() {
            try {
                val id = cameras.cameraIdList.first {
                    cameras.getCameraCharacteristics(it).get(CameraCharacteristics.LENS_FACING) ==
                        CameraCharacteristics.LENS_FACING_BACK
                }
                val properties = cameras.getCameraCharacteristics(id)
                val sizes = checkNotNull(properties.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP))
                    .getOutputSizes(ImageFormat.JPEG)
                val size = sizes.filter { maxOf(it.width, it.height) <= 1280 }
                    .maxByOrNull { it.width.toLong() * it.height }
                    ?: sizes.minBy { it.width.toLong() * it.height }
                rotation = properties.get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 0
                val output = ImageReader.newInstance(size.width, size.height, ImageFormat.JPEG, 1)
                reader = output
                output.setOnImageAvailableListener({ source ->
                    if (active !== this) return@setOnImageAvailableListener
                    val bytes = runCatching {
                        source.acquireNextImage()?.use { image ->
                            val buffer = image.planes[0].buffer
                            if (buffer.remaining() > 512 * 1024) null
                            else ByteArray(buffer.remaining()).also { buffer.get(it) }
                        }
                    }.getOrNull()
                    finish(bytes)
                }, handler)
                handler.postDelayed(timeout, 2500)
                cameras.openCamera(id, object : CameraDevice.StateCallback() {
                    override fun onOpened(camera: CameraDevice) {
                        if (active !== this@Shot) {
                            camera.close()
                            return
                        }
                        device = camera
                        configure(camera, output)
                    }

                    override fun onDisconnected(camera: CameraDevice) = failed(camera)

                    override fun onError(camera: CameraDevice, error: Int) = failed(camera)

                    private fun failed(camera: CameraDevice) {
                        if (device !== camera) camera.close()
                        finish(null)
                    }
                }, handler)
            } catch (_: Exception) {
                finish(null)
            }
        }

        @Suppress("DEPRECATION")
        private fun configure(camera: CameraDevice, output: ImageReader) {
            try {
                camera.createCaptureSession(listOf(output.surface),
                    object : CameraCaptureSession.StateCallback() {
                        override fun onConfigured(configured: CameraCaptureSession) {
                            if (active !== this@Shot) {
                                configured.close()
                                return
                            }
                            session = configured
                            captureIfReady()
                        }

                        override fun onConfigureFailed(configured: CameraCaptureSession) {
                            configured.close()
                            finish(null)
                        }
                    }, handler)
            } catch (_: Exception) {
                finish(null)
            }
        }

        private fun captureIfReady() {
            if (done == null) return
            val configured = session ?: return
            val camera = device ?: return
            val output = reader ?: return
            try {
                val request = camera.createCaptureRequest(CameraDevice.TEMPLATE_STILL_CAPTURE)
                request.addTarget(output.surface)
                request.set(CaptureRequest.JPEG_ORIENTATION, rotation)
                request.set(CaptureRequest.JPEG_QUALITY, 78.toByte())
                configured.capture(request.build(), null, handler)
            } catch (_: Exception) {
                finish(null)
            }
        }

        fun finish(bytes: ByteArray?) {
            if (active !== this) return
            active = null
            handler.removeCallbacks(timeout)
            runCatching { session?.close() }
            runCatching { device?.close() }
            runCatching { reader?.close() }
            done?.invoke(bytes)
        }
    }
}
