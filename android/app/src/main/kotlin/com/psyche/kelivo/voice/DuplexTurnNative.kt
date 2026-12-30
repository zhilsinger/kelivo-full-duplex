package com.psyche.kelivo.voice

/**
 * JNI bindings for the DuplexTurn-Nano v2.1 (40 ms KV-cached) CPU ONNX
 * runtime in `libduplexturn_jni.so`. The ONNX Runtime shared library itself is
 * the `libonnxruntime.so` already packaged by sherpa_onnx_android; nothing
 * else is bundled.
 */
object DuplexTurnNative {
    /** Null when the native library could not be loaded on this ABI. */
    var loadError: String? = null
        private set
    private var loaded = false

    init {
        try {
            System.loadLibrary("duplexturn_jni")
            loaded = true
        } catch (error: Throwable) {
            loadError = error.message ?: error.javaClass.simpleName
        }
    }

    fun isLoaded(): Boolean = loaded

    external fun nativeCreate(modelPath: String, numThreads: Int): Long

    /** Returns [pComplete, pIncompleteHold, pFillerHesitation, hasPrediction] or null on error. */
    external fun nativePushPcm(handle: Long, pcm16: ByteArray): FloatArray?

    external fun nativeReset(handle: Long): Boolean

    external fun nativeTicks(handle: Long): Long

    external fun nativeModelInfo(): String

    external fun nativeDestroy(handle: Long)
}
