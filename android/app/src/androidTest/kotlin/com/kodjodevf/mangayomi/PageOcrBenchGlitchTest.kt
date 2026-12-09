package com.kodjodevf.mangayomi

import android.util.Log
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import org.json.JSONObject
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class PageOcrBenchGlitchTest {
    private val tag = "OcrMeasure"
    private val source = File("/data/local/tmp/ocr")
    private val model = File(source, "model").path
    private val args get() = InstrumentationRegistry.getArguments()

    private fun npu(lib: String): File {
        val files = InstrumentationRegistry.getInstrumentation().targetContext.filesDir
        val npu = File(files, "ocr-bench/$lib").apply { mkdirs() }
        File(source, lib).listFiles()!!.filter { it.name.endsWith(".so") }.forEach { it.copyTo(File(npu, it.name), overwrite = true) }
        return npu
    }

    private fun floats(file: File): FloatArray {
        val bytes = file.readBytes()
        val out = FloatArray(bytes.size / 4)
        ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN).asFloatBuffer().get(out)
        return out
    }

    private fun ints(file: File): IntArray {
        val bytes = file.readBytes()
        val out = IntArray(bytes.size / 4)
        ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN).asIntBuffer().get(out)
        return out
    }

    private fun inputs(dir: File, line: Int, bos: Int): Map<String, Any> = mapOf(
        "pixel_values" to floats(File(dir, "line${line}_pixel_values.bin")),
        "pos_embeds" to floats(File(dir, "line${line}_pos_embeds.bin")),
        "bos" to bos,
        "vis_attn_mask" to floats(File(dir, "line${line}_vis_attn_mask.bin")),
        "unshuffle_idx" to ints(File(dir, "line${line}_unshuffle_idx.bin")),
        "dw_idx9" to ints(File(dir, "line${line}_dw_idx9.bin")),
        "cf_mask" to floats(File(dir, "line${line}_cf_mask.bin")),
        "dec_vis_mask" to floats(File(dir, "line${line}_dec_vis_mask.bin")),
        "bos_mask" to floats(File(dir, "line${line}_bos_mask.bin")),
        "cos_vis" to floats(File(dir, "line${line}_cos_vis.bin")),
        "sin_vis" to floats(File(dir, "line${line}_sin_vis.bin")),
    )

    private fun runLines(label: String, prefill: (Map<String, Any>) -> Int, decode: (Map<String, Any>) -> Int) {
        val dir = File(source, args.getString("inputs") ?: "inputs1")
        val meta = JSONObject(File(dir, "meta.json").readText())
        val lines = meta.getJSONArray("lines")
        val cos = floats(File(dir, "cos.bin"))
        val sin = floats(File(dir, "sin.bin"))
        val eos = meta.getInt("eos")
        val pad = meta.getInt("pad")
        var matched = 0
        var prefillTotal = 0L
        var decodeTotal = 0L
        var stepsTotal = 0
        for (i in 0 until lines.length()) {
            val expected = lines.getJSONObject(i).getJSONArray("tokens").let { a -> List(a.length()) { a.getInt(it) } }
            val lens = lines.getJSONObject(i).getInt("lens")
            val t0 = System.nanoTime()
            var token = prefill(inputs(dir, i, meta.getInt("bos")))
            val t1 = System.nanoTime()
            val tokens = mutableListOf(token)
            val mask = FloatArray(256)
            for (s in 0 until lens) mask[s] = 1f
            mask[128] = 1f
            var steps = 0
            for (step in 1 until 128) {
                if (token == eos || token == pad) break
                val slot = 128 + step
                mask[slot] = 1f
                token = decode(mapOf("token" to token, "cos" to cos.copyOfRange(step * 32, step * 32 + 32), "sin" to sin.copyOfRange(step * 32, step * 32 + 32), "mask" to mask, "slot" to slot))
                tokens.add(token)
                steps++
            }
            val t2 = System.nanoTime()
            val match = tokens == expected
            if (match) matched++
            prefillTotal += (t1 - t0) / 1000000
            decodeTotal += (t2 - t1) / 1000000
            stepsTotal += steps
            Log.i(tag, "$label line $i prefill ${(t1 - t0) / 1000000} ms decode ${(t2 - t1) / 1000000} ms ($steps steps) match=$match got=$tokens expected=$expected")
        }
        Log.i(tag, "$label SUMMARY matched $matched/${lines.length()} prefill total $prefillTotal ms decode total $decodeTotal ms ($stepsTotal steps, ${if (stepsTotal > 0) decodeTotal / stepsTotal else 0} ms/step)")
    }

    @Test
    fun bench() {
        val lib = args.getString("lib") ?: "npu"
        val device = args.getString("units") ?: "auto"
        val npu = npu(lib)
        PageOcrGlitch.prepack = args.getString("prepack") != "false"
        val started = System.nanoTime()
        PageOcrGlitch.load(model, npu.path, true, device)
        Log.i(tag, "$lib/$device load ${(System.nanoTime() - started) / 1000000} ms")
        val page = File(source, "${args.getString("inputs") ?: "inputs1"}/page.png").path
        for (n in 0 until 3) {
            val t = System.nanoTime()
            val det = PageOcrGlitch.detect(page, 1088, 1536)
            Log.i(tag, "$lib/$device detect#$n ${(System.nanoTime() - t) / 1000000} ms rw=${det["rw"]} rh=${det["rh"]}")
        }
        runLines("$lib/$device", { PageOcrGlitch.prefill(it) }, { PageOcrGlitch.decode(it) })
        assertTrue("gpu attempt marker cleared", !File(npu, "ocr-gpu-attempt").exists())
        if (args.getString("repeat") == "true") runLines("$lib/$device#2", { PageOcrGlitch.prefill(it) }, { PageOcrGlitch.decode(it) })
    }
}
