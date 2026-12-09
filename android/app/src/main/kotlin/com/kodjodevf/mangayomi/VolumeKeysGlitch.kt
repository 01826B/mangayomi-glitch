package com.kodjodevf.mangayomi

import android.view.KeyEvent
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

object VolumeKeysGlitch {
    private var channel: MethodChannel? = null
    @Volatile private var enabled = false

    fun attach(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "com.kodjodevf.mangayomi.glitch/volume_keys").also {
            it.setMethodCallHandler { call, result ->
                when (call.method) {
                    "setEnabled" -> {
                        enabled = call.arguments as? Boolean ?: false
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    fun dispatch(event: KeyEvent): Boolean {
        if (!enabled) return false
        val down = when (event.keyCode) {
            KeyEvent.KEYCODE_VOLUME_DOWN -> true
            KeyEvent.KEYCODE_VOLUME_UP -> false
            else -> return false
        }
        if (event.action == KeyEvent.ACTION_DOWN) {
            channel?.invokeMethod("volume", if (down) "down" else "up")
        }
        return true
    }
}
