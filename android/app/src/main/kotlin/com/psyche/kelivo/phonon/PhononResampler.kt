package com.psyche.kelivo.phonon

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.roundToInt
import kotlin.math.sin

/**
 * Stateful mono audio converter for the Phonon streaming path.
 *
 * Phonon emits 24 kHz mono float samples in [-1, 1] as callback chunks whose
 * boundaries do not align with any resampling period. The full-duplex audio
 * session's native AudioTrack runs at 16 kHz mono PCM16, so every chunk is
 * low-pass filtered and resampled to the session rate here, then serialized as
 * little-endian PCM16 for `FullDuplexAudioBridge.enqueuePlayback`.
 *
 * Implementation: 9-tap Hann-windowed sinc interpolation evaluated at the
 * fractional source position of each output sample. The filter cutoff is
 * `min(1, targetRate / sourceRate)`, which suppresses content above the target
 * Nyquist before downsampling (24 kHz -> 16 kHz drops the 8-12 kHz band).
 * The tap weights are normalized to unit DC gain so the truncated kernel does
 * not introduce fractional-phase-dependent gain ripple (e.g. a constant 0.5
 * signal used to alternate between ~16376 and ~16361 PCM16 codes).
 *
 * One instance per utterance; not thread-safe.
 */
class PhononResampler(
    private val sourceRate: Int = 24000,
    private val targetRate: Int = 16000,
) {
    init {
        require(sourceRate > 0 && targetRate > 0) { "sample rates must be positive" }
    }

    private val step: Double = sourceRate.toDouble() / targetRate.toDouble()
    private val cutoff: Double = minOf(1.0, targetRate.toDouble() / sourceRate.toDouble())
    private val halfTaps: Int = 4

    private var buffer = FloatArray(8192)
    private var bufLen = 0
    private var bufStart = 0L
    private var nextSrcPos = 0.0
    private var sourceEnd = 0L
    private var flushed = false

    /** Resamples [input] (source-rate floats) and returns any now-available PCM16LE bytes. */
    fun process(input: FloatArray): ByteArray {
        check(!flushed) { "resampler already flushed" }
        if (input.isEmpty()) return EMPTY
        append(input)
        return drain()
    }

    /**
     * Zero-pads the tail and returns the remaining PCM16LE bytes. Call once at
     * the end of an utterance; further [process] calls are rejected.
     */
    fun flush(): ByteArray {
        if (flushed) return EMPTY
        flushed = true
        append(FloatArray(halfTaps + 2))
        return drain()
    }

    private fun append(input: FloatArray) {
        ensureCapacity(bufLen + input.size)
        System.arraycopy(input, 0, buffer, bufLen, input.size)
        bufLen += input.size
        sourceEnd += input.size
    }

    private fun ensureCapacity(needed: Int) {
        if (needed <= buffer.size) return
        var capacity = buffer.size
        while (capacity < needed) capacity *= 2
        buffer = buffer.copyOf(capacity)
    }

    private fun sampleAt(index: Long): Float {
        if (index < 0 || index >= sourceEnd) return 0f
        val offset = index - bufStart
        if (offset < 0 || offset >= bufLen) return 0f
        return buffer[offset.toInt()]
    }

    private fun weightsFor(frac: Double): DoubleArray {
        val weights = DoubleArray(halfTaps * 2 + 1)
        var m = 0
        for (k in -halfTaps..halfTaps) {
            val d = k - frac
            val window = if (kotlin.math.abs(d) < halfTaps) {
                0.5 * (1.0 + cos(PI * d / halfTaps))
            } else {
                0.0
            }
            val x = cutoff * d
            val sinc = if (kotlin.math.abs(x) < 1e-12) 1.0 else sin(PI * x) / (PI * x)
            weights[m++] = cutoff * sinc * window
        }
        // Normalize to unit DC gain. The truncated kernel's coefficient sum
        // varies with the fractional phase; without this, a constant signal
        // ripples by ~0.15% (about 25 PCM16 codes at half amplitude).
        var sum = 0.0
        for (w in weights) sum += w
        if (sum != 0.0) {
            for (i in weights.indices) weights[i] /= sum
        }
        return weights
    }

    private fun drain(): ByteArray {
        val inputRemaining = bufLen
        val estimate = ((inputRemaining / step).toInt() + 4).coerceAtLeast(4)
        var out = ByteArray(estimate * 2)
        var outLen = 0
        while (true) {
            val pos = nextSrcPos
            val base = floor(pos).toLong()
            val frac = pos - base
            // Highest tap index is base + halfTaps.
            if (base + halfTaps >= bufStart + bufLen) break
            val weights = weightsFor(frac)
            var sum = 0.0
            var tapIndex = base - halfTaps
            for (w in weights) {
                sum += sampleAt(tapIndex) * w
                tapIndex++
            }
            val s = (sum * 32767.0).roundToInt().coerceIn(-32768, 32767)
            if (outLen + 2 > out.size) out = out.copyOf(out.size * 2)
            out[outLen++] = (s and 0xFF).toByte()
            out[outLen++] = ((s shr 8) and 0xFF).toByte()
            nextSrcPos += step
        }
        prune()
        return if (outLen == out.size) out else out.copyOf(outLen)
    }

    private fun prune() {
        // Keep the lowest tap still needed by the next output position.
        val lowestNeeded = floor(nextSrcPos).toLong() - halfTaps
        val drop = (lowestNeeded - bufStart).coerceAtLeast(0L).coerceAtMost(bufLen.toLong()).toInt()
        if (drop <= 0) return
        val remaining = bufLen - drop
        System.arraycopy(buffer, drop, buffer, 0, remaining)
        bufLen = remaining
        bufStart += drop
    }

    private companion object {
        val EMPTY = ByteArray(0)
    }
}
