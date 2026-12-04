package com.dramaru.app

import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioManager
import android.os.Build
import android.os.Bundle
import android.view.View
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.util.function.Consumer

class MainActivity : FlutterActivity() {
    private var protectionChannel: MethodChannel? = null
    private var pushChannel: MethodChannel? = null
    private var initialPushPayload: String? = null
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
        extractPushPayload(intent)?.let { initialPushPayload = it }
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

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        extractPushPayload(intent)?.let { payload ->
            val channel = pushChannel
            if (channel != null) {
                channel.invokeMethod("onTap", payload)
            } else {
                initialPushPayload = payload
            }
        }
    }

    private fun extractPushPayload(intent: Intent?): String? {
        val extras = intent?.extras ?: return null
        val kind = extras.getString("kind") ?: return null
        val user = extras.getString("user") ?: return null
        if (extras.getString("v") != "1") return null
        val json = JSONObject()
        json.put("v", 1)
        json.put("kind", kind)
        json.put("user", user)
        extras.getString("drama")?.takeIf { it.isNotEmpty() }?.let { json.put("drama", it) }
        return json.toString()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        pushChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dramaru/push_token")
        PushBridge.onToken = { token ->
            pushChannel?.invokeMethod("onToken", mapOf("token" to token, "environment" to "production"))
        }
        pushChannel!!.setMethodCallHandler { call, result ->
            when (call.method) {
                "register" -> PushBridge.register { token ->
                    result.success(token?.let { mapOf("token" to it, "environment" to "production") })
                }
                "getToken" -> result.success(
                    PushBridge.currentToken()?.let { mapOf("token" to it, "environment" to "production") }
                )
                "getInitialPayload" -> {
                    val payload = initialPushPayload
                    initialPushPayload = null
                    result.success(payload)
                }
                else -> result.notImplemented()
            }
        }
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
