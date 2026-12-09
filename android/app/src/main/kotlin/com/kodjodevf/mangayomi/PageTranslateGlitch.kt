package com.kodjodevf.mangayomi

import android.content.Context
import android.net.Uri
import android.util.Log
import com.google.android.gms.common.moduleinstall.ModuleInstall
import com.google.android.gms.common.moduleinstall.ModuleInstallRequest
import com.google.mlkit.vision.text.TextRecognizer
import com.google.android.gms.common.ConnectionResult
import com.google.android.gms.common.GoogleApiAvailability
import com.google.mlkit.nl.translate.TranslateLanguage
import com.google.mlkit.nl.translate.Translation
import com.google.mlkit.nl.translate.Translator
import com.google.mlkit.nl.translate.TranslatorOptions
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions
import com.google.mlkit.vision.text.japanese.JapaneseTextRecognizerOptions
import com.google.mlkit.vision.text.korean.KoreanTextRecognizerOptions
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import com.google.mlkit.common.model.DownloadConditions
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

object PageTranslateGlitch {
    private const val TAG = "GlitchTranslate"
    private val translators = HashMap<String, Translator>()

    private fun recognizer(lang: String): TextRecognizer = TextRecognition.getClient(
        when (lang.take(2)) {
            "ja" -> JapaneseTextRecognizerOptions.Builder().build()
            "ko" -> KoreanTextRecognizerOptions.Builder().build()
            "zh" -> ChineseTextRecognizerOptions.Builder().build()
            else -> TextRecognizerOptions.DEFAULT_OPTIONS
        }
    )

    private fun translator(source: String?, target: String): Translator {
        val from = source?.let { TranslateLanguage.fromLanguageTag(it.take(2)) } ?: TranslateLanguage.JAPANESE
        val to = TranslateLanguage.fromLanguageTag(target) ?: TranslateLanguage.ENGLISH
        return translators.getOrPut("$from>$to") {
            Translation.getClient(TranslatorOptions.Builder().setSourceLanguage(from).setTargetLanguage(to).build())
        }
    }

    fun attach(context: Context, engine: FlutterEngine) {
        Log.i(TAG, "attach")
        MethodChannel(engine.dartExecutor.binaryMessenger, "glitch/page_translate").setMethodCallHandler { call, result ->
            when (call.method) {
                "supported" -> {
                    val status = GoogleApiAvailability.getInstance().isGooglePlayServicesAvailable(context)
                    Log.i(TAG, "play services status=$status")
                    result.success(status == ConnectionResult.SUCCESS)
                }
                "prepare" -> {
                    val lang = call.argument<String>("source") ?: "ja"
                    val target = call.argument<String>("target") ?: "en"
                    Log.i(TAG, "prepare $lang>$target")
                    val recognizer = recognizer(lang)
                    ModuleInstall.getClient(context)
                        .installModules(ModuleInstallRequest.newBuilder().addApi(recognizer).build())
                        .addOnSuccessListener { r ->
                            Log.i(TAG, "recognizer module installed=${r.areModulesAlreadyInstalled()}")
                            translator(lang, target).downloadModelIfNeeded(DownloadConditions.Builder().build())
                                .addOnSuccessListener { Log.i(TAG, "translation model ready"); result.success(null) }
                                .addOnFailureListener { e -> Log.w(TAG, "translation model", e); result.error("prepare", e.message, null) }
                        }
                        .addOnFailureListener { e -> Log.w(TAG, "recognizer module", e); result.error("prepare", e.message, null) }
                }
                "recognize" -> {
                    val source = call.argument<String>("source")
                    if (source == null) { result.error("args", null, null); return@setMethodCallHandler }
                    val lang = call.argument<String>("lang") ?: "ja"
                    Log.i(TAG, "recognize $lang $source")
                    try {
                        val image = InputImage.fromFilePath(context, Uri.fromFile(File(source)))
                        val width = image.width.toDouble()
                        val height = image.height.toDouble()
                        val recognizer = recognizer(lang)
                        recognizer.process(image)
                            .addOnSuccessListener { text ->
                                val lines = ArrayList<Map<String, Any>>()
                                text.textBlocks.forEachIndexed { b, block ->
                                    for (line in block.lines) {
                                        val box = line.boundingBox ?: continue
                                        if (line.text.isBlank()) continue
                                        lines.add(mapOf(
                                            "x" to box.left / width, "y" to box.top / height,
                                            "w" to box.width() / width, "h" to box.height() / height,
                                            "text" to line.text, "b" to b,
                                        ))
                                    }
                                }
                                recognizer.close()
                                Log.i(TAG, "recognized ${lines.size} lines")
                                result.success(lines)
                            }
                            .addOnFailureListener { e -> recognizer.close(); Log.w(TAG, "recognize", e); result.error("recognize", e.message, null) }
                    } catch (e: Exception) {
                        result.error("recognize", e.message, null)
                    }
                }
                "translate" -> {
                    val texts = call.argument<List<String>>("texts")
                    val target = call.argument<String>("target")
                    if (texts == null || target == null) { result.error("args", null, null); return@setMethodCallHandler }
                    val translator = translator(call.argument<String>("source"), target)
                    Log.i(TAG, "translate ${texts.size} texts")
                    val out = ArrayList<String>(texts)
                    fun next(index: Int) {
                        if (index >= texts.size) { result.success(out); return }
                        translator.translate(texts[index])
                            .addOnSuccessListener { out[index] = it; next(index + 1) }
                            .addOnFailureListener { e -> Log.w(TAG, "translate", e); result.error("translate", e.message, null) }
                    }
                    translator.downloadModelIfNeeded(DownloadConditions.Builder().build())
                        .addOnSuccessListener { next(0) }
                        .addOnFailureListener { e -> Log.w(TAG, "translation model", e); result.error("translate", e.message, null) }
                }
                else -> result.notImplemented()
            }
        }
    }
}
