package com.kodjodevf.mangayomi

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.nio.FloatBuffer
import java.util.UUID
import java.util.concurrent.Executors

object NpuUpscaleGlitch {
    private const val TAG = "GlitchNpu"

    data class Spec(val tile: Int, val shrink: Int, val border: Int, val reflect: Boolean, val gaps: Int = 0) {
        val pad get() = shrink + border
        val stride get() = tile - 2 * pad
    }

    private val specs = mapOf(
        "janai-span" to Spec(256, 0, 21, false),
        "waifu2x" to Spec(256, 7, 0, true),
        "realesrgan" to Spec(256, 0, 20, false),
        "realcugan" to Spec(256, 18, 0, true, 384),
    )
    private val executor = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val lock = Object()
    private var paused = false
    private val jobs = HashSet<Int>()
    private val sessions = HashMap<String, OrtSession>()
    private var loadedModel: String? = null
    private var supported: Boolean? = null
    private var loaded = false

    fun attach(context: Context, engine: FlutterEngine) {
        MethodChannel(engine.dartExecutor.binaryMessenger, "glitch/image_npu").setMethodCallHandler { call, result ->
            when (call.method) {
                "supported" -> executor.execute {
                    val value = supported()
                    main.post { result.success(value) }
                }
                "pause" -> {
                    synchronized(lock) { paused = call.argument<Boolean>("paused") ?: false; lock.notifyAll() }
                    result.success(null)
                }
                "cancel" -> {
                    synchronized(lock) { call.argument<Int>("id")?.let { jobs.remove(it) }; lock.notifyAll() }
                    result.success(null)
                }
                "run" -> {
                    val id = call.argument<Int>("id")
                    val source = call.argument<String>("source")
                    val target = call.argument<String>("target")
                    val model = call.argument<String>("model")
                    val limit = call.argument<Int>("limit")
                    val dir = call.argument<String>("dir")
                    if (id == null || source == null || target == null || model == null || limit == null || dir == null) {
                        result.success(-1)
                        return@setMethodCallHandler
                    }
                    synchronized(lock) { jobs.add(id) }
                    executor.execute {
                        val status = try {
                            run(dir, model, source, target, limit.toLong()) {
                                synchronized(lock) {
                                    while (paused && jobs.contains(id)) lock.wait()
                                    jobs.contains(id)
                                }
                            }
                        } catch (e: Throwable) {
                            Log.w(TAG, "run $model", e)
                            -1
                        }
                        File(dir, "attempt").delete()
                        synchronized(lock) { jobs.remove(id) }
                        main.post { result.success(status) }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun qualcomm(): Boolean =
        (Build.VERSION.SDK_INT >= 31 && Build.SOC_MANUFACTURER.equals("Qualcomm", true)) ||
            Build.HARDWARE.startsWith("qcom", true)

    private fun supported(): Boolean {
        supported?.let { return it }
        val value = try {
            Build.VERSION.SDK_INT >= 30 && qualcomm() && Build.SUPPORTED_ABIS.contains("arm64-v8a")
        } catch (e: Throwable) {
            Log.i(TAG, "unsupported: $e")
            false
        }
        supported = value
        return value
    }

    private fun open(dir: String, model: String, context: String? = null): OrtSession =
        OrtSession.SessionOptions().use { options ->
            options.setIntraOpNumThreads(2)
            options.addConfigEntry("session.disable_cpu_ep_fallback", "1")
            if (context != null) {
                options.addConfigEntry("ep.context_enable", "1")
                options.addConfigEntry("ep.context_embed_mode", "1")
                options.addConfigEntry("ep.context_file_path", context)
            }
            options.addQnn(mapOf("backend_path" to "$dir/libQnnHtp.so", "enable_htp_fp16_precision" to "1"))
            OrtEnvironment.getEnvironment().createSession(model, options)
        }

    private fun session(dir: String, name: String): OrtSession? {
        sessions[name]?.let { return it }
        val base = name.removeSuffix("-stats")
        if (loadedModel != base) {
            sessions.values.forEach { it.close() }
            sessions.clear()
            loadedModel = base
        }
        try {
            val attempt = File(dir, "attempt")
            attempt.writeText("load")
            if (!loaded) {
                System.load("$dir/libonnxruntime.so")
                loaded = true
            }
            val started = System.nanoTime()
            val model = "$dir/$name.onnx"
            val cache = File(dir, "cache/$name.onnx")
            val part = File(dir, "cache/$name.onnx.part")
            var session = if (!cache.isFile) null else try {
                attempt.writeText("$name cache")
                open(dir, cache.path)
            } catch (e: Throwable) {
                Log.w(TAG, "NPU cache $name unreadable", e)
                cache.delete()
                null
            }
            val cached = session != null
            if (session == null) {
                try {
                    cache.parentFile?.mkdirs()
                    part.delete()
                    attempt.writeText("$name compile")
                    open(dir, model, part.path).close()
                    attempt.writeText("$name reopen")
                    if (part.renameTo(cache)) session = open(dir, cache.path)
                } catch (e: Throwable) {
                    Log.w(TAG, "NPU cache $name not written", e)
                    cache.delete()
                } finally {
                    part.delete()
                }
            }
            if (session == null) attempt.writeText("$name plain")
            val ready = session ?: open(dir, model)
            attempt.writeText("$name run")
            Log.i(TAG, "session $name cached=$cached ${(System.nanoTime() - started) / 1000000} ms cache=${cache.length()}")
            sessions[name] = ready
            return ready
        } catch (e: Throwable) {
            Log.w(TAG, "NPU model $name unavailable", e)
            return null
        }
    }

    private fun run(dir: String, name: String, source: String, target: String, limit: Long, proceed: () -> Boolean): Int {
        val spec = specs[name] ?: return -3
        if (!supported() || !File(dir, "libQnnHtp.so").isFile) return -3
        val model = session(dir, name) ?: let { supported = false; return -3 }
        val stats = if (spec.gaps > 0) session(dir, "$name-stats") ?: let { supported = false; return -3 } else null
        if (!proceed()) return 0
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(source, bounds)
        val width = bounds.outWidth
        val height = bounds.outHeight
        if (width <= 0 || height <= 0) return -3
        if (width.toLong() * height > limit) return -2
        val bitmap = BitmapFactory.decodeFile(source, BitmapFactory.Options().apply { inPreferredConfig = Bitmap.Config.ARGB_8888 })
            ?: return -1
        val rgba = IntArray(width * height)
        bitmap.getPixels(rgba, 0, width, 0, 0, width, height)
        bitmap.recycle()
        val tile = spec.tile
        val pad = spec.pad
        val stride = spec.stride
        val plane = tile * tile
        val input = FloatBuffer.allocate(3 * plane)
        val gaps = FloatBuffer.allocate(maxOf(spec.gaps, 1))
        val env = OrtEnvironment.getEnvironment()
        fun index(value: Int, length: Int): Int {
            if (spec.reflect) {
                if (length == 1) return 0
                val period = (length - 1) * 2
                val wrapped = ((value % period) + period) % period
                return minOf(wrapped, period - wrapped)
            }
            return value.coerceIn(0, length - 1)
        }
        fun load(x: Int, y: Int) {
            for (ty in 0 until tile) {
                val sy = index(y - pad + ty, height)
                for (tx in 0 until tile) {
                    val p = rgba[sy * width + index(x - pad + tx, width)]
                    val t = ty * tile + tx
                    input.put(t, ((p shr 16) and 0xff) / 255f)
                    input.put(plane + t, ((p shr 8) and 0xff) / 255f)
                    input.put(2 * plane + t, (p and 0xff) / 255f)
                }
            }
        }
        fun feed(): Map<String, OnnxTensor> {
            val image = OnnxTensor.createTensor(env, input, longArrayOf(1, 3, tile.toLong(), tile.toLong()))
            if (spec.gaps == 0) return mapOf("image" to image)
            try {
                return mapOf("image" to image, "gaps" to OnnxTensor.createTensor(env, gaps, longArrayOf(1, spec.gaps.toLong())))
            } catch (e: Throwable) {
                image.close()
                throw e
            }
        }
        if (stats != null) {
            val totals = DoubleArray(spec.gaps)
            var tiles = 0
            for (y in 0 until height step stride) for (x in 0 until width step stride) {
                if (!proceed()) return 0
                load(x, y)
                val inputs = mapOf("image" to OnnxTensor.createTensor(env, input, longArrayOf(1, 3, tile.toLong(), tile.toLong())))
                try {
                    stats.run(inputs).use { outputs ->
                        val means = (outputs[0] as OnnxTensor).floatBuffer
                        if (means.remaining() != spec.gaps) return -1
                        for (i in 0 until spec.gaps) totals[i] += means.get(i).toDouble()
                    }
                } finally { inputs.values.forEach { it.close() } }
                tiles++
            }
            for (i in 0 until spec.gaps) gaps.put(i, (totals[i] / maxOf(tiles, 1)).toFloat())
        }
        val expected = (tile - 2 * spec.shrink) * 2
        val offset = spec.border * 2
        val result = Bitmap.createBitmap(width * 2, height * 2, Bitmap.Config.ARGB_8888)
        val temporary = File("$target.${UUID.randomUUID()}.part")
        try {
            val band = IntArray(stride * 2 * stride * 2)
            for (y in 0 until height step stride) for (x in 0 until width step stride) {
                if (!proceed()) return 0
                load(x, y)
                val inputs = feed()
                try {
                    model.run(inputs).use { outputs ->
                        val tensor = outputs[0] as OnnxTensor
                        val shape = tensor.info.shape
                        if (shape.size != 4 || shape[1] != 3L || shape[2] != expected.toLong() || shape[3] != expected.toLong()) return -1
                        val values = tensor.floatBuffer
                        val oplane = expected * expected
                        val keepW = minOf(stride, width - x) * 2
                        val keepH = minOf(stride, height - y) * 2
                        for (oy in 0 until keepH) {
                            val row = (oy + offset) * expected + offset
                            for (ox in 0 until keepW) {
                                val i = row + ox
                                val r = (values.get(i) * 255f + 0.5f).toInt().coerceIn(0, 255)
                                val g = (values.get(oplane + i) * 255f + 0.5f).toInt().coerceIn(0, 255)
                                val b = (values.get(2 * oplane + i) * 255f + 0.5f).toInt().coerceIn(0, 255)
                                band[oy * keepW + ox] = (0xff shl 24) or (r shl 16) or (g shl 8) or b
                            }
                        }
                        result.setPixels(band, 0, keepW, x * 2, y * 2, keepW, keepH)
                    }
                } finally { inputs.values.forEach { it.close() } }
            }
            if (!proceed()) return 0
            FileOutputStream(temporary).use { stream ->
                if (!result.compress(Bitmap.CompressFormat.JPEG, 95, stream)) return -1
            }
            if (!proceed()) return 0
            return if (temporary.renameTo(File(target))) 1 else -1
        } finally {
            result.recycle()
            temporary.delete()
        }
    }
}
