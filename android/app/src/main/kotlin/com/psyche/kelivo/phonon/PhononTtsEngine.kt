package com.psyche.kelivo.phonon

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.os.SystemClock
import android.system.Os
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.security.MessageDigest
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicLong

/**
 * On-device Phonon CPU TTS host for the full-duplex voice call.
 *
 * Runs the `libptts_ffi.so` CPU build (built from gradium-ai/xn-ptts with the
 * Android NDK, see third_party/phonon/) through the upstream JNA wrapper and
 * streams resampled PCM16 chunks to Dart. Dart feeds those chunks into
 * `FullDuplexAudioBridge.enqueuePlayback` so assistant speech plays through the
 * same native AudioTrack / audio session as the AEC capture path.
 *
 * Platform channel `com.psyche.kelivo/phonon_tts`:
 * - Dart -> native:
 *     status() -> map
 *     prepare() -> map (extract bundled phonon-31m-en model if needed, load it)
 *     synthesize({id, text, sampleRate}) -> true (chunks arrive asynchronously)
 *     cancel() -> true
 *     shutdown() -> true
 * - native -> Dart:
 *     onChunk({id, pcm})  pcm: mono PCM16 little-endian at sampleRate
 *     onDone({id, cancelled, chunks, samples, ttfaMs, totalMs, error})
 *
 * The model (Apache-2.0 phonon-31m-en, ~65 MB) is bundled in the APK assets and
 * extracted once into filesDir. The library and model are re-loaded lazily; if
 * the ABI library is missing or loading fails the Dart adapter falls back to
 * Kelivo's existing TTS provider path.
 */
class PhononTtsEngine(private val context: Context) {

    companion object {
        const val CHANNEL = "com.psyche.kelivo/phonon_tts"
        const val MODEL_ASSET_DIR = "phonon/phonon-31m-en"
        const val MODEL_VERSION = "phonon-31m-en@a924866d9e6e2ad91fc3c797d3ef28587f021026-v1"
        const val SOURCE_RATE = PhononConfig.SOURCE_RATE
        const val TARGET_RATE = PhononConfig.TARGET_RATE
        const val LANG = PhononConfig.LANG
        const val RAYON_THREADS = PhononConfig.RAYON_THREADS
        const val LICENSE = "Apache-2.0 (model weights); MIT OR Apache-2.0 (xn-ptts runtime)"

        private data class ModelFile(val name: String, val size: Long, val sha256: String)

        private val MODEL_FILES = listOf(
            ModelFile(
                "config.json",
                4634L,
                "b5d0f88353638370d94035b7d73d7d6577c0554d78f8d7ecfd40490aae39ae85",
            ),
            ModelFile(
                "tokenizer.json",
                277967L,
                "691a00068fa7b989f2f3e5ae5daa2d1a5bb319f2d5360deafcfb19a8bb6e7936",
            ),
            ModelFile(
                "model.q8.gguf",
                64512352L,
                "a7d9aad2cd6dc66473f24a08bc6d2939030ef4d751ef82349361fbef3272dbae",
            ),
            ModelFile(
                "default-voice.safetensors",
                256136L,
                "dc537478eaadc1a5257fcda2e3501ab81e14c111a5d95a5838f350db2afd0f1a",
            ),
        )

        val MODEL_BYTES: Long = MODEL_FILES.sumOf { it.size }
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "phonon-tts").apply { isDaemon = true }
    }

    @Volatile
    private var channel: MethodChannel? = null

    @Volatile
    private var engine: PhononTTS? = null

    @Volatile
    private var loadError: String? = null

    @Volatile
    private var preparing: Boolean = false

    @Volatile
    private var voices: List<String> = emptyList()

    @Volatile
    private var extractedPath: String? = null

    private val cancelGeneration = AtomicLong(0)

    /** Binds (or rebinds) the method channel on the shared Flutter engine. */
    fun bind(messenger: BinaryMessenger) {
        val ch = MethodChannel(messenger, CHANNEL)
        channel = ch
        ch.setMethodCallHandler { call, result -> handleCall(call, result) }
    }

    private fun handleCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "status", "version" -> result.success(statusMap())
            "prepare" -> {
                worker.execute {
                    val map = prepareBlocking()
                    mainHandler.post { result.success(map) }
                }
            }
            "synthesize" -> {
                val id = call.argument<Int>("id")
                val text = call.argument<String>("text")
                val sampleRate = call.argument<Int>("sampleRate") ?: TARGET_RATE
                if (id == null || text.isNullOrBlank()) {
                    result.error("invalid_args", "synthesize needs id and non-empty text", null)
                    return
                }
                if (sampleRate !in 8000..48000) {
                    result.error("invalid_args", "unsupported sampleRate $sampleRate", null)
                    return
                }
                // Capture the cancel generation at submit time so a cancel issued
                // while this utterance is queued also stops it.
                val generation = cancelGeneration.get()
                worker.execute { synthesizeBlocking(id, text, sampleRate, generation) }
                result.success(true)
            }
            "cancel" -> {
                cancel()
                result.success(true)
            }
            "shutdown" -> {
                cancel()
                worker.execute { closeEngine() }
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    /** Cancels the active or queued utterance. Safe from any thread. */
    fun cancel() {
        cancelGeneration.incrementAndGet()
    }

    private fun statusMap(): Map<String, Any?> {
        val loaded = engine != null
        return mapOf(
            "available" to (libraryPresent() && modelBundled()),
            "loaded" to loaded,
            "preparing" to preparing,
            "libraryPresent" to libraryPresent(),
            "modelBundled" to modelBundled(),
            "modelVersion" to MODEL_VERSION,
            "modelBytes" to MODEL_BYTES,
            "sourceRate" to SOURCE_RATE,
            "targetRate" to TARGET_RATE,
            "voices" to voices,
            "error" to loadError,
            "rayonThreads" to RAYON_THREADS,
            "license" to LICENSE,
            "mode" to "phonon-cpu-streaming",
            "voice" to PhononConfig.VOICE,
            "outputGain" to PhononConfig.OUTPUT_GAIN,
            "limiterKnee" to PhononConfig.LIMITER_KNEE,
            "resamplerTaps" to PhononConfig.RESAMPLER_TAPS,
            "resamplerKaiserBeta" to PhononConfig.RESAMPLER_KAISER_BETA,
            "resamplerCutoffScale" to PhononConfig.RESAMPLER_CUTOFF_SCALE,
            "resamplerPhases" to PhononConfig.RESAMPLER_PHASES,
            "resamplerCutoff" to PhononConfig.cutoffFor(SOURCE_RATE, TARGET_RATE),
        )
    }

    private fun libraryPresent(): Boolean {
        val dir = context.applicationInfo.nativeLibraryDir ?: return false
        return File(dir, "libptts_ffi.so").isFile
    }

    @Volatile
    private var modelBundledCache: Boolean? = null

    private fun modelBundled(): Boolean {
        modelBundledCache?.let { return it }
        val bundled = try {
            val names = context.assets.list(MODEL_ASSET_DIR)?.toSet() ?: emptySet()
            MODEL_FILES.all { names.contains(it.name) }
        } catch (_: Throwable) {
            false
        }
        modelBundledCache = bundled
        return bundled
    }

    /** Runs on the single worker thread. Loads once and returns status map. */
    private fun prepareBlocking(): Map<String, Any?> {
        if (engine != null) return statusMap().plus("ok" to true)
        preparing = true
        loadError = null
        try {
            // Phonon uses Rayon for its CPU kernels; the default (one thread per
            // core) is wrong on big.LITTLE phones. Must be set before ptts_new.
            try {
                Os.setenv("RAYON_NUM_THREADS", RAYON_THREADS, true)
            } catch (_: Throwable) {
            }
            val dir = ensureModelExtracted()
            val instance = PhononTTS(dir.absolutePath, LANG)
            val available = instance.voices
            if (available.contains(PhononConfig.VOICE)) {
                instance.setVoice(PhononConfig.VOICE)
            } else if (available.isNotEmpty()) {
                instance.setVoice(available.first())
            }
            voices = available
            engine = instance
            extractedPath = dir.absolutePath
            preparing = false
            return statusMap().plus("ok" to true)
        } catch (t: Throwable) {
            // Missing libptts_ffi.so (unsupported ABI), corrupt assets, JNA load
            // failure, or model load failure all land here. Keep the reason for
            // diagnostics; Dart falls back to the provider TTS path.
            loadError = (t.message ?: t.javaClass.simpleName).take(400)
            preparing = false
            return statusMap().plus("ok" to false)
        }
    }

    private fun ensureModelExtracted(): File {
        val target = File(context.filesDir, MODEL_ASSET_DIR)
        val marker = File(target, ".model-version")
        if (isExtractionCurrent(target, marker)) return target
        if (target.exists()) target.deleteRecursively()
        if (!target.mkdirs() && !target.isDirectory) {
            throw IOException("cannot create model directory ${target.absolutePath}")
        }
        for (spec in MODEL_FILES) {
            extractAsset(spec, File(target, spec.name))
        }
        marker.writeText(MODEL_VERSION)
        return target
    }

    private fun isExtractionCurrent(target: File, marker: File): Boolean {
        if (!target.isDirectory || !marker.isFile) return false
        val version = try {
            marker.readText().trim()
        } catch (_: Throwable) {
            return false
        }
        if (version != MODEL_VERSION) return false
        return MODEL_FILES.all { spec ->
            val file = File(target, spec.name)
            file.isFile && file.length() == spec.size
        }
    }

    private fun extractAsset(spec: ModelFile, dest: File) {
        val assetPath = "$MODEL_ASSET_DIR/${spec.name}"
        val tmp = File(dest.parentFile, "${spec.name}.tmp")
        val digest = MessageDigest.getInstance("SHA-256")
        var copied = 0L
        context.assets.open(assetPath).use { input ->
            FileOutputStream(tmp).use { output ->
                val buffer = ByteArray(64 * 1024)
                while (true) {
                    val read = input.read(buffer)
                    if (read < 0) break
                    output.write(buffer, 0, read)
                    digest.update(buffer, 0, read)
                    copied += read
                }
                output.fd.sync()
            }
        }
        if (copied != spec.size) {
            tmp.delete()
            throw IOException("asset $assetPath size $copied != expected ${spec.size}")
        }
        val actual = digest.digest().joinToString("") { "%02x".format(it) }
        if (!actual.equals(spec.sha256, ignoreCase = true)) {
            tmp.delete()
            throw IOException("asset $assetPath sha256 mismatch: $actual")
        }
        if (dest.exists()) dest.delete()
        if (!tmp.renameTo(dest)) {
            tmp.delete()
            throw IOException("cannot move $assetPath into ${dest.absolutePath}")
        }
    }

    /** Runs on the single worker thread. Streams resampled PCM16 chunks for one utterance. */
    private fun synthesizeBlocking(id: Int, text: String, sampleRate: Int, generation: Long) {
        if (generation != cancelGeneration.get()) {
            postDone(id, cancelled = true, chunks = 0, samples = 0, ttfaMs = -1.0, totalMs = 0.0, error = null, outRate = sampleRate)
            return
        }
        val started = SystemClock.elapsedRealtime()
        var active = engine
        if (active == null) {
            val map = prepareBlocking()
            if (map["ok"] != true) {
                postDone(
                    id,
                    cancelled = false,
                    chunks = 0,
                    samples = 0,
                    ttfaMs = -1.0,
                    totalMs = (SystemClock.elapsedRealtime() - started).toDouble(),
                    error = loadError ?: "Phonon model is not available",
                    outRate = sampleRate,
                )
                return
            }
            active = engine
        }
        if (active == null) {
            postDone(id, false, 0, 0, -1.0, 0.0, "Phonon engine missing after load", outRate = sampleRate)
            return
        }
        Process.setThreadPriority(Process.THREAD_PRIORITY_AUDIO)
        val resampler = PhononResampler(SOURCE_RATE, sampleRate)
        var chunks = 0
        var samples = 0
        var ttfaMs = -1.0
        var error: String? = null
        var resultTtfa = -1.0
        var resultTotal = -1.0
        try {
            val result = active.speak(text) { floats ->
                if (generation != cancelGeneration.get()) return@speak false
                val pcm = resampler.process(floats)
                if (pcm.isNotEmpty()) {
                    if (ttfaMs < 0) ttfaMs = (SystemClock.elapsedRealtime() - started).toDouble()
                    chunks++
                    samples += pcm.size / 2
                    postChunk(id, pcm)
                }
                generation == cancelGeneration.get()
            }
            resultTtfa = result.ttfaMs
            resultTotal = result.totalMs
            if (generation == cancelGeneration.get()) {
                val tail = resampler.flush()
                if (tail.isNotEmpty()) {
                    if (ttfaMs < 0) ttfaMs = (SystemClock.elapsedRealtime() - started).toDouble()
                    chunks++
                    samples += tail.size / 2
                    postChunk(id, tail)
                }
            }
        } catch (t: Throwable) {
            error = (t.message ?: t.javaClass.simpleName).take(400)
        }
        val totalMs = (SystemClock.elapsedRealtime() - started).toDouble()
        val cancelled = generation != cancelGeneration.get()
        postDone(id, cancelled, chunks, samples, ttfaMs, totalMs, error, resultTtfa, resultTotal, outRate = sampleRate)
    }

    private fun closeEngine() {
        val current = engine
        engine = null
        voices = emptyList()
        try {
            current?.close()
        } catch (_: Throwable) {
        }
    }

    private fun postChunk(id: Int, pcm: ByteArray) {
        mainHandler.post {
            channel?.invokeMethod("onChunk", mapOf("id" to id, "pcm" to pcm))
        }
    }

    private fun postDone(
        id: Int,
        cancelled: Boolean,
        chunks: Int,
        samples: Int,
        ttfaMs: Double,
        totalMs: Double,
        error: String?,
        resultTtfaMs: Double = -1.0,
        resultTotalMs: Double = -1.0,
        outRate: Int = TARGET_RATE,
    ) {
        val payload = mapOf(
            "id" to id,
            "cancelled" to cancelled,
            "chunks" to chunks,
            "samples" to samples,
            "sampleRate" to outRate,
            "ttfaMs" to ttfaMs,
            "totalMs" to totalMs,
            "resultTtfaMs" to resultTtfaMs,
            "resultTotalMs" to resultTotalMs,
            "error" to error,
        )
        mainHandler.post { channel?.invokeMethod("onDone", payload) }
    }
}

/** Same lifecycle pattern as VoiceSessionChannel: static attach for the shared FlutterEngine. */
object PhononTtsChannel {
    const val CHANNEL = PhononTtsEngine.CHANNEL

    @Volatile
    private var engine: PhononTtsEngine? = null

    fun attach(context: Context, messenger: BinaryMessenger) {
        val appContext = context.applicationContext
        val instance = engine ?: synchronized(this) {
            engine ?: PhononTtsEngine(appContext).also { engine = it }
        }
        instance.bind(messenger)
    }

    fun cancel() {
        engine?.cancel()
    }
}
