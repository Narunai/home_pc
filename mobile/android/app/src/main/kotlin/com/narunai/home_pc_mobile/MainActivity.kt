package com.narunai.home_pc_mobile

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.media.projection.MediaProjectionManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "com.narunai.home_pc_mobile/screen_share"
        private const val REQ_MEDIA_PROJECTION = 8701
    }

    private var pendingResult: MethodChannel.Result? = null
    private var pendingWsUrl: String = ""
    private var pendingQuality: Int = 60
    private var pendingFps: Int = 15
    private var pendingMaxWidth: Int = 540

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startShare" -> {
                        val wsUrl = call.argument<String>("wsUrl") ?: ""
                        if (wsUrl.isBlank()) {
                            result.error("INVALID_ARGS", "wsUrl is required", null)
                            return@setMethodCallHandler
                        }
                        pendingResult = result
                        pendingWsUrl = wsUrl
                        pendingQuality = call.argument<Int>("quality") ?: 60
                        pendingFps = call.argument<Int>("fps") ?: 15
                        pendingMaxWidth = call.argument<Int>("maxWidth") ?: 540

                        val mpManager =
                            getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
                        @Suppress("DEPRECATION")
                        startActivityForResult(
                            mpManager.createScreenCaptureIntent(),
                            REQ_MEDIA_PROJECTION
                        )
                    }

                    "stopShare" -> {
                        val stopIntent = Intent(this, ScreenShareService::class.java).apply {
                            action = ScreenShareService.ACTION_STOP
                        }
                        startService(stopIntent)
                        result.success(true)
                    }

                    "getStatus" -> {
                        result.success(
                            mapOf(
                                "sharing" to ScreenShareService.isRunning,
                                "error" to ScreenShareService.lastError
                            )
                        )
                    }

                    else -> result.notImplemented()
                }
            }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_MEDIA_PROJECTION) {
            val res = pendingResult
            pendingResult = null
            if (resultCode == Activity.RESULT_OK && data != null) {
                val serviceIntent = Intent(this, ScreenShareService::class.java).apply {
                    action = ScreenShareService.ACTION_START
                    putExtra(ScreenShareService.EXTRA_RESULT_CODE, resultCode)
                    putExtra(ScreenShareService.EXTRA_RESULT_DATA, data)
                    putExtra(ScreenShareService.EXTRA_WS_URL, pendingWsUrl)
                    putExtra(ScreenShareService.EXTRA_QUALITY, pendingQuality)
                    putExtra(ScreenShareService.EXTRA_FPS, pendingFps)
                    putExtra(ScreenShareService.EXTRA_MAX_WIDTH, pendingMaxWidth)
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    startForegroundService(serviceIntent)
                } else {
                    startService(serviceIntent)
                }
                res?.success(true)
            } else {
                res?.success(false)
            }
        }
    }
}
