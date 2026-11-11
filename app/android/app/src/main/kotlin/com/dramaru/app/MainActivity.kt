package com.dramaru.app

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioManager
import android.os.Build
import android.os.Bundle
import android.view.View
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.function.Consumer

class MainActivity : FlutterActivity() {
    private var protectionChannel: MethodChannel? = null
    private var captured = false
    private var captureCallbackRegistered = false
    private var detectionFailure = false
    private val captureCallback = Consumer<Int> { state ->
        captured = state == WindowManager.SCREEN_RECORDING_STATE_VISIBLE
        protectionChannel?.invokeMethod("captureChanged", captured)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val audio = getSystemService(Context.AUDIO_SERVICE) as AudioManager
            audio.setAllowedCapturePolicy(AudioAttributes.ALLOW_CAPTURE_BY_NONE)
        }
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.VANILLA_ICE_CREAM) {
            // This protects MediaProjection recordings only. Do not set
            // FLAG_SECURE: the product intentionally allows screenshots.
            window.decorView.contentSensitivity = View.CONTENT_SENSITIVITY_SENSITIVE
        }
    }

    override fun onStart() {
        super.onStart()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.VANILLA_ICE_CREAM) {
            try {
                val state = windowManager.addScreenRecordingCallback(mainExecutor, captureCallback)
                captureCallbackRegistered = true
                detectionFailure = false
                captureCallback.accept(state)
            } catch (error: RuntimeException) {
                detectionFailure = true
                protectionChannel?.invokeMethod("protectionUnavailable", null)
            }
        }
    }

    override fun onStop() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.VANILLA_ICE_CREAM && captureCallbackRegistered) {
            windowManager.removeScreenRecordingCallback(captureCallback)
            captureCallbackRegistered = false
        }
        super.onStop()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // The build number (versionCode, the number after + in pubspec.yaml)
        // for the server's forced / offered update check (get_app_config).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dramaru/app_info")
            .setMethodCallHandler { call, result ->
                if (call.method != "build") {
                    result.notImplemented()
                } else {
                    try {
                        val info = packageManager.getPackageInfo(packageName, 0)
                        val code = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                            info.longVersionCode.toInt()
                        } else {
                            @Suppress("DEPRECATION")
                            info.versionCode
                        }
                        result.success(code)
                    } catch (error: Exception) {
                        result.success(null)
                    }
                }
            }
        protectionChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dramaru/screen_protection")
        protectionChannel!!
            .setMethodCallHandler { call, result ->
                if (call.method != "isCaptured") {
                    result.notImplemented()
                } else if (Build.VERSION.SDK_INT < Build.VERSION_CODES.VANILLA_ICE_CREAM) {
                    // Earlier Android cannot distinguish recording from a
                    // screenshot through public APIs. Preserve screenshot access.
                    result.error("UNSUPPORTED_ANDROID_VERSION", "Recording protection requires Android 15", null)
                } else if (detectionFailure) {
                    result.error("PROTECTION_UNAVAILABLE", "Recording detection is unavailable", null)
                } else {
                    result.success(captured)
                }
            }
    }
}
