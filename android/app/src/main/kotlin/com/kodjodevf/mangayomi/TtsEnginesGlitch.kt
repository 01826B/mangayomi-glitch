package com.kodjodevf.mangayomi

import android.content.Context
import android.content.Intent
import android.speech.tts.TextToSpeech
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

object TtsEnginesGlitch {
    fun attach(context: Context, messenger: BinaryMessenger) {
        MethodChannel(messenger, "com.kodjodevf.mangayomi.glitch/tts_engines").setMethodCallHandler { call, result ->
            if (call.method != "list") return@setMethodCallHandler result.notImplemented()
            val pm = context.packageManager
            result.success(
                pm.queryIntentServices(Intent(TextToSpeech.Engine.INTENT_ACTION_TTS_SERVICE), 0)
                    .associate { it.serviceInfo.packageName to it.loadLabel(pm).toString() }
            )
        }
    }
}
