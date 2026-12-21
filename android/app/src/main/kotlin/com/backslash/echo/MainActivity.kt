package com.backslash.echo

import android.content.Context
import android.os.PowerManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    // Keeps the processor running while a reply is written with the screen
    // locked. A foreground service keeps Echo alive, but without this the
    // CPU sleeps soon after the screen turns off and the reply stops.
    // Held only for one reply, and always released after 15 minutes.
    private var wakeLock: PowerManager.WakeLock? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "echo/wake_lock")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "acquire" -> {
                        val minutes = call.argument<Int>("minutes") ?: 15
                        val lock = wakeLock ?: (getSystemService(Context.POWER_SERVICE) as PowerManager)
                            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "Echo:reply")
                            .also {
                                it.setReferenceCounted(false)
                                wakeLock = it
                            }
                        lock.acquire(minutes * 60_000L)
                        result.success(true)
                    }
                    "release" -> {
                        wakeLock?.let { if (it.isHeld) it.release() }
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onDestroy() {
        wakeLock?.let { if (it.isHeld) it.release() }
        super.onDestroy()
    }
}
