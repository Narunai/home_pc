package com.narunai.home_pc_mobile

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.Bitmap
import android.graphics.PixelFormat
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.ImageReader
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.util.DisplayMetrics
import android.view.WindowManager
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString.Companion.toByteString
import java.io.ByteArrayOutputStream
import java.util.concurrent.TimeUnit

class ScreenShareService : Service() {

    companion object {
        const val ACTION_START = "com.narunai.home_pc_mobile.START_SHARE"
        const val ACTION_STOP = "com.narunai.home_pc_mobile.STOP_SHARE"

        const val EXTRA_RESULT_CODE = "result_code"
        const val EXTRA_RESULT_DATA = "result_data"
        const val EXTRA_WS_URL = "ws_url"
        const val EXTRA_QUALITY = "quality"
        const val EXTRA_FPS = "fps"
        const val EXTRA_MAX_WIDTH = "max_width"

        private const val CHANNEL_ID = "home_pc_screen_share"
        private const val NOTIF_ID = 8787
        private const val MAX_WS_QUEUE_BYTES = 64L * 1024L

        @Volatile
        var isRunning: Boolean = false

        @Volatile
        var lastError: String? = null
    }

    private var mediaProjection: MediaProjection? = null
    private var virtualDisplay: VirtualDisplay? = null
    private var imageReader: ImageReader? = null
    private var handlerThread: HandlerThread? = null
    private var captureHandler: Handler? = null

    private var okHttpClient: OkHttpClient? = null
    private var webSocket: WebSocket? = null
    @Volatile
    private var wsOpen: Boolean = false

    private var lastFrameSentMs: Long = 0L
    private var minFrameIntervalMs: Long = 50L
    private var compressQuality: Int = 45

    // Reused per-frame buffers to avoid GC pauses
    private var reusableRawBmp: Bitmap? = null
    private var reusableRawBmpWidth: Int = 0
    private var reusableRawBmpHeight: Int = 0
    private val reusableBaos = ByteArrayOutputStream(32 * 1024)

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent == null || intent.action == ACTION_STOP) {
            stopSharing()
            stopSelf()
            return START_NOT_STICKY
        }

        if (intent.action == ACTION_START) {
            val resultCode = intent.getIntExtra(EXTRA_RESULT_CODE, Activity.RESULT_CANCELED)
            val resultData: Intent? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableExtra(EXTRA_RESULT_DATA, Intent::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableExtra(EXTRA_RESULT_DATA)
            }
            val wsUrl = intent.getStringExtra(EXTRA_WS_URL) ?: ""
            compressQuality = intent.getIntExtra(EXTRA_QUALITY, 45).coerceIn(20, 90)
            val fps = intent.getIntExtra(EXTRA_FPS, 20).coerceIn(5, 30)
            minFrameIntervalMs = (1000L / fps).coerceAtLeast(33L)
            val maxWidth = intent.getIntExtra(EXTRA_MAX_WIDTH, 480).coerceIn(280, 1080)

            if (resultCode != Activity.RESULT_OK || resultData == null || wsUrl.isBlank()) {
                lastError = "Missing MediaProjection permission or WebSocket URL"
                stopSelf()
                return START_NOT_STICKY
            }

            startForegroundNotification()
            startProjectionAndStream(resultCode, resultData, wsUrl, maxWidth)
        }
        return START_NOT_STICKY
    }

    private fun startForegroundNotification() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "Home PC Screen Share",
                NotificationManager.IMPORTANCE_LOW
            )
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.createNotificationChannel(channel)
        }

        val stopIntent = Intent(this, ScreenShareService::class.java).apply {
            action = ACTION_STOP
        }
        val stopPending = PendingIntent.getService(
            this,
            0,
            stopIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        val notification = builder
            .setContentTitle("Home PC Remote กำลังแชร์หน้าจอ")
            .setContentText("กำลังส่งภาพหน้าจอมือถือไปยังคอมพิวเตอร์")
            .setSmallIcon(android.R.drawable.ic_menu_camera)
            .addAction(
                Notification.Action.Builder(
                    null,
                    "หยุดแชร์จอ",
                    stopPending
                ).build()
            )
            .setOngoing(true)
            .build()

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIF_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
            )
        } else {
            startForeground(NOTIF_ID, notification)
        }
    }

    private fun compressFormat(): Bitmap.CompressFormat {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            Bitmap.CompressFormat.WEBP_LOSSY
        } else {
            @Suppress("DEPRECATION")
            Bitmap.CompressFormat.WEBP
        }
    }

    private fun startProjectionAndStream(
        resultCode: Int,
        resultData: Intent,
        wsUrl: String,
        maxWidth: Int
    ) {
        stopSharing()
        lastError = null

        try {
            val mpManager = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
            val projection = mpManager.getMediaProjection(resultCode, resultData)
            if (projection == null) {
                lastError = "Unable to obtain MediaProjection"
                stopSelf()
                return
            }
            mediaProjection = projection

            handlerThread = HandlerThread("PhoneMirrorCapture").apply { start() }
            captureHandler = Handler(handlerThread!!.looper)

            projection.registerCallback(
                object : MediaProjection.Callback() {
                    override fun onStop() {
                        stopSharing()
                        stopSelf()
                    }
                },
                captureHandler
            )

            okHttpClient = OkHttpClient.Builder()
                .connectTimeout(8, TimeUnit.SECONDS)
                .readTimeout(0, TimeUnit.MILLISECONDS)
                .pingInterval(15, TimeUnit.SECONDS)
                .build()

            val request = Request.Builder().url(wsUrl).build()
            webSocket = okHttpClient!!.newWebSocket(
                request,
                object : WebSocketListener() {
                    override fun onOpen(ws: WebSocket, response: Response) {
                        wsOpen = true
                        lastError = null
                    }

                    override fun onFailure(ws: WebSocket, t: Throwable, response: Response?) {
                        wsOpen = false
                        lastError = "Connection failed: ${t.message}"
                        stopSharing()
                        stopSelf()
                    }

                    override fun onClosed(ws: WebSocket, code: Int, reason: String) {
                        wsOpen = false
                    }
                }
            )

            val wm = getSystemService(Context.WINDOW_SERVICE) as WindowManager
            val metrics = DisplayMetrics()
            @Suppress("DEPRECATION")
            wm.defaultDisplay.getRealMetrics(metrics)
            val screenW = metrics.widthPixels.coerceAtLeast(320)
            val screenH = metrics.heightPixels.coerceAtLeast(320)
            val densityDpi = metrics.densityDpi

            val scale = if (screenW > maxWidth) maxWidth.toFloat() / screenW.toFloat() else 1.0f
            val capW = ((screenW * scale).toInt() / 2) * 2
            val capH = ((screenH * scale).toInt() / 2) * 2
            val fmt = compressFormat()

            imageReader = ImageReader.newInstance(capW, capH, PixelFormat.RGBA_8888, 2)
            imageReader!!.setOnImageAvailableListener(
                { reader ->
                    val image = reader.acquireLatestImage() ?: return@setOnImageAvailableListener
                    try {
                        val now = System.currentTimeMillis()
                        val ws = webSocket
                        if (!wsOpen || ws == null || now - lastFrameSentMs < minFrameIntervalMs) {
                            return@setOnImageAvailableListener
                        }
                        // Strict 64KB queue cap: drop stale frames to eliminate lag buildup
                        if (ws.queueSize() > MAX_WS_QUEUE_BYTES) {
                            return@setOnImageAvailableListener
                        }
                        lastFrameSentMs = now

                        val plane = image.planes[0]
                        val buffer = plane.buffer
                        val pixelStride = plane.pixelStride
                        val rowStride = plane.rowStride
                        val rowPadding = rowStride - pixelStride * capW
                        val bmpWidth = capW + rowPadding / pixelStride

                        var rawBmp = reusableRawBmp
                        if (rawBmp == null || rawBmp.isRecycled || reusableRawBmpWidth != bmpWidth || reusableRawBmpHeight != capH) {
                            rawBmp?.recycle()
                            rawBmp = Bitmap.createBitmap(bmpWidth, capH, Bitmap.Config.ARGB_8888)
                            reusableRawBmp = rawBmp
                            reusableRawBmpWidth = bmpWidth
                            reusableRawBmpHeight = capH
                        }
                        rawBmp.copyPixelsFromBuffer(buffer)

                        val toEncode = if (bmpWidth != capW) {
                            Bitmap.createBitmap(rawBmp, 0, 0, capW, capH)
                        } else {
                            rawBmp
                        }

                        reusableBaos.reset()
                        toEncode.compress(fmt, compressQuality, reusableBaos)
                        if (toEncode !== rawBmp) {
                            toEncode.recycle()
                        }
                        ws.send(reusableBaos.toByteArray().toByteString())
                    } catch (e: Exception) {
                        lastError = e.message
                    } finally {
                        image.close()
                    }
                },
                captureHandler
            )

            virtualDisplay = projection.createVirtualDisplay(
                "HomePCPhoneMirror",
                capW,
                capH,
                densityDpi,
                DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,
                imageReader!!.surface,
                null,
                captureHandler
            )
            isRunning = true
        } catch (e: Exception) {
            lastError = e.message ?: "Failed to start screen share"
            stopSharing()
            stopSelf()
        }
    }

    private fun stopSharing() {
        isRunning = false
        wsOpen = false
        try {
            virtualDisplay?.release()
        } catch (_: Exception) {
        }
        virtualDisplay = null

        try {
            imageReader?.close()
        } catch (_: Exception) {
        }
        imageReader = null

        try {
            mediaProjection?.stop()
        } catch (_: Exception) {
        }
        mediaProjection = null

        try {
            reusableRawBmp?.recycle()
        } catch (_: Exception) {
        }
        reusableRawBmp = null

        try {
            webSocket?.close(1000, "Stopped")
        } catch (_: Exception) {
        }
        webSocket = null

        try {
            okHttpClient?.dispatcher?.executorService?.shutdown()
        } catch (_: Exception) {
        }
        okHttpClient = null

        try {
            handlerThread?.quitSafely()
        } catch (_: Exception) {
        }
        handlerThread = null
        captureHandler = null
    }

    override fun onDestroy() {
        stopSharing()
        super.onDestroy()
    }
}
