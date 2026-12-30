package com.psyche.kelivo.voice

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/**
 * Platform channel bridge for the adaptive turn-taking model
 * (`com.psyche.kelivo/duplex_turn`).
 *
 * Dart -> native:
 *  - `initialize` {threads} -> model metadata map
 *  - `pushPcm` {bytes: Uint8List PCM16 mono 16 kHz} -> [pComplete, pHold, pFiller, hasPrediction]
 *  - `reset` -> bool
 *  - `release` -> null
 *  - `info` -> map
 *
 * All model work runs on a single background executor so inference never
 * blocks the Android main thread and ticks stay strictly ordered. On any
 * failure the Dart side falls back to the deterministic turn-taking policy.
 */
object DuplexTurnChannel {
    const val CHANNEL = "com.psyche.kelivo/duplex_turn"
    const val MODEL_ASSET =
        "flutter_assets/assets/models/duplexturn/duplexturn_nano_v21_eou_int8.onnx"
    const val MODEL_FILE = "duplexturn_nano_v21_eou_int8.onnx"
    const val MODEL_ID = "duplexturn-nano-v21-eou-int8"
    const val MODEL_LICENSE = "Apache-2.0"
    const val MODEL_BYTES = 21047374L

    private var channel: MethodChannel? = null
    private var appContext: Context? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private val executor = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "duplexturn-onnx").apply { isDaemon = true }
    }

    @Volatile
    private var handle: Long = 0L

    @Volatile
    private var lastError: String? = null

    fun attach(context: Context, messenger: BinaryMessenger) {
        appContext = context.applicationContext
        val ch = MethodChannel(messenger, CHANNEL)
        channel = ch
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "initialize" -> {
                    val args = call.arguments as? Map<*, *> ?: emptyMap<String, Any?>()
                    val threads = (args["threads"] as? Number)?.toInt() ?: 4
                    submit(result) { initializeBlocking(threads) }
                }
                "pushPcm" -> {
                    val args = call.arguments as? Map<*, *> ?: emptyMap<String, Any?>()
                    val bytes = args["bytes"] as? ByteArray
                    submit(result) { pushBlocking(bytes) }
                }
                "reset" -> submit(result) { resetBlocking() }
                "release" -> submit(result) { releaseBlocking() }
                "info" -> submit(result) { infoBlocking() }
                else -> result.notImplemented()
            }
        }
    }

    private fun <T> submit(result: MethodChannel.Result, task: () -> T) {
        executor.execute {
            try {
                val value = task()
                mainHandler.post { result.success(value) }
            } catch (error: Throwable) {
                val message = error.message ?: error.javaClass.simpleName
                lastError = message
                mainHandler.post { result.error("duplex_turn_error", message, null) }
            }
        }
    }

    private fun initializeBlocking(threads: Int): Map<String, Any?> {
        val existing = handle
        if (existing != 0L) return infoMap(threads)
        if (!DuplexTurnNative.isLoaded()) {
            throw IllegalStateException(
                "duplexturn_jni unavailable: ${DuplexTurnNative.loadError ?: "unknown"}"
            )
        }
        val ctx = appContext ?: throw IllegalStateException("Android context is not attached")
        val modelFile = ensureModelFile(ctx)
        val created = DuplexTurnNative.nativeCreate(modelFile.absolutePath, threads.coerceIn(1, 4))
        if (created == 0L) throw IllegalStateException("DuplexTurn-Nano model failed to load")
        handle = created
        lastError = null
        return infoMap(threads)
    }

    private fun pushBlocking(bytes: ByteArray?): List<Float>? {
        val current = handle
        if (current == 0L) throw IllegalStateException("model not initialized")
        if (bytes == null || bytes.isEmpty()) return null
        val probs = DuplexTurnNative.nativePushPcm(current, bytes)
            ?: throw IllegalStateException("DuplexTurn-Nano inference failed")
        return probs.toList()
    }

    private fun resetBlocking(): Boolean {
        val current = handle
        if (current == 0L) return false
        return DuplexTurnNative.nativeReset(current)
    }

    private fun releaseBlocking(): Boolean {
        val current = handle
        if (current != 0L) {
            handle = 0L
            DuplexTurnNative.nativeDestroy(current)
        }
        return true
    }

    private fun infoBlocking(): Map<String, Any?> {
        val ready = handle != 0L
        val nativeInfo = if (DuplexTurnNative.isLoaded()) {
            runCatching { DuplexTurnNative.nativeModelInfo() }.getOrNull()
        } else null
        return mapOf(
            "ready" to ready,
            "model" to MODEL_ID,
            "license" to MODEL_LICENSE,
            "bytes" to MODEL_BYTES,
            "native" to nativeInfo,
            "error" to lastError,
        )
    }

    private fun infoMap(threads: Int): Map<String, Any?> = mapOf(
        "ready" to true,
        "model" to MODEL_ID,
        "license" to MODEL_LICENSE,
        "bytes" to MODEL_BYTES,
        "threads" to threads,
        "ticks" to if (handle != 0L) DuplexTurnNative.nativeTicks(handle) else 0L,
    )

    private fun ensureModelFile(ctx: Context): File {
        val dir = File(ctx.filesDir, "duplexturn").apply { mkdirs() }
        val out = File(dir, MODEL_FILE)
        if (out.isFile && out.length() == MODEL_BYTES) return out
        val tmp = File(dir, "$MODEL_FILE.tmp")
        ctx.assets.open(MODEL_ASSET).use { input ->
            tmp.outputStream().use { output -> input.copyTo(output) }
        }
        if (out.exists()) out.delete()
        if (!tmp.renameTo(out)) {
            tmp.copyTo(out, overwrite = true)
            tmp.delete()
        }
        if (out.length() != MODEL_BYTES) {
            throw IllegalStateException("copied model size mismatch: ${out.length()}")
        }
        return out
    }
}
