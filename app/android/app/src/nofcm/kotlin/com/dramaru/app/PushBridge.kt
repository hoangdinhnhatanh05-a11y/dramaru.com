package com.dramaru.app

import android.app.Service
import android.content.Intent
import android.os.IBinder

// Stub active when app/android/app/google-services.json is not present yet.
// Dropping google-services.json into app/android/app/ switches the build to src/fcm/kotlin automatically.
object PushBridge {
    @Volatile
    var onToken: ((String) -> Unit)? = null

    fun currentToken(): String? = null

    fun register(callback: (String?) -> Unit) {
        callback(null)
    }
}

class DramaRuMessagingService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null
}
