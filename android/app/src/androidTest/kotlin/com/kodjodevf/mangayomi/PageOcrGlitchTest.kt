package com.kodjodevf.mangayomi

import ai.onnxruntime.OrtEnvironment
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class PageOcrGlitchTest {
    private val source = File("/data/local/tmp/ocr")
    private val model = File(source, "model").path

    private fun npu(): File {
        val files = InstrumentationRegistry.getInstrumentation().targetContext.filesDir
        val npu = File(files, "ocr-check/npu").apply { mkdirs() }
        File(source, "npu/libonnxruntime.so").copyTo(File(npu, "libonnxruntime.so"), overwrite = true)
        return npu
    }

    @Test
    fun sessionsOpenWithTheAppOptions() {
        System.load(File(npu(), "libonnxruntime.so").path)
        val prepack = InstrumentationRegistry.getArguments().getString("prepack") != "false"
        for (name in listOf("det", "nova_prefill", "nova_decode")) {
            PageOcrGlitch.options(4).use { options ->
                if (!prepack) options.addConfigEntry("session.disable_prepacking", "1")
                OrtEnvironment.getEnvironment().createSession("$model/$name.onnx", options).close()
            }
        }
    }

    @Test
    fun orderFollowsTheComputeUnitChoice() {
        assertEquals(listOf("gpu", "npu", "cpu"), PageOcrGlitch.order("auto", true, true))
        assertEquals(listOf("npu", "cpu"), PageOcrGlitch.order("auto", true, false))
        assertEquals(listOf("gpu", "npu", "cpu"), PageOcrGlitch.order("gpu", true, false))
        assertEquals(listOf("gpu", "npu", "cpu"), PageOcrGlitch.order("npu", true, true))
        assertEquals(listOf("cpu"), PageOcrGlitch.order("cpu", true, true))
        assertEquals(listOf("cpu"), PageOcrGlitch.order("auto", false, true))
    }

    @Test
    fun novaLoadsAndRunsOnHtpAndCpu() {
        val npu = npu()
        val n = 256
        val l = 128
        for (htp in listOf(true, false)) {
            PageOcrGlitch.load(model, npu.path, htp)
            val token = PageOcrGlitch.prefill(mapOf(
                "pixel_values" to FloatArray(n * 768), "pos_embeds" to FloatArray(n * 768), "bos" to 16001,
                "vis_attn_mask" to FloatArray(n), "unshuffle_idx" to IntArray(l * 4), "dw_idx9" to IntArray(l * 9),
                "cf_mask" to FloatArray(8 * l * l), "dec_vis_mask" to FloatArray(l), "bos_mask" to FloatArray(l + 1),
                "cos_vis" to FloatArray(l * 32), "sin_vis" to FloatArray(l * 32),
            ))
            assertTrue("prefill token $token", token in 0 until 16004)
            val next = PageOcrGlitch.decode(mapOf(
                "token" to token, "cos" to FloatArray(32), "sin" to FloatArray(32), "mask" to FloatArray(n) { 1f }, "slot" to l + 1,
            ))
            assertTrue("decode token $next", next in 0 until 16004)
        }
    }
}
