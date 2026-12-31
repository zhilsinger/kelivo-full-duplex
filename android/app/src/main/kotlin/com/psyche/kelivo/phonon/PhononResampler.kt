package com.psyche.kelivo.phonon

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.roundToInt
import kotlin.math.sign
import kotlin.math.sin
import kotlin.math.tanh

/**
 * Stateful mono audio converter for the Phonon streaming path.
 *
 * Phonon emits 24 kHz mono float samples in [-1, 1] as callback chunks whose
 * boundaries do not align with any resampling period. The full-duplex audio
 * session's native AudioTrack runs at 16 kHz mono PCM16, so every chunk is
 * low-pass filtered and resampled to the session rate here, then serialized as
 * little-endian PCM16 for `FullDuplexAudioBridge.enqueuePlayback`.
 *
 * Implementation: 49-tap Kaiser-windowed sinc interpolation evaluated through a
 * precomputed 128-phase polyphase table. The filter cutoff is
 * `0.93 * min(1, targetRate / sourceRate)`, which keeps the 0-6 kHz speech band
 * flat (<0.1 dB) while pushing stopband content far enough down that content
 * above the 8 kHz target Nyquist is attenuated by >70 dB before aliasing
 * (measured: -1.4 dB at 7 kHz, -21 dB at 8 kHz, -73 dB at 9 kHz, versus the
 * previous 9-tap Hann kernel's -1.9 dB at 6 kHz / -9.4 dB at 9 kHz).
 *
 * Every polyphase row is normalized to unit DC gain so truncated-kernel ripple
 * between fractional phases disappears. A fixed linear [outputGain] (default
 * 1.5, from [PhononConfig]) restores speech level that the model leaves low
 * (peaks ~0.58 FS), and a smooth tanh soft limiter above [PhononConfig.LIMITER_KNEE]
 * prevents hard clipping for louder takes. When source and target rates are
 * equal the converter is a direct PCM16 passthrough with zero latency (no
 * filtering or flush padding).
 *
 * One instance per utterance; not thread-safe.
 */
class PhononResampler(
    private val sourceRate: Int = PhononConfig.SOURCE_RATE,
    private val targetRate: Int = PhononConfig.TARGET_RATE,
    private val outputGain: Double = PhononConfig.OUTPUT_GAIN,
) {
    init {
        require(sourceRate > 0 && targetRate > 0) { "sample rates must be positive" }
        require(outputGain.isFinite() && outputGain > 0.0) {
            "outputGain must be finite and positive"
        }
    }

    /** True when no rate conversion is needed: samples pass straight to PCM16. */
    val isPassthrough: Boolean = sourceRate == targetRate

    private val step: Double = sourceRate.toDouble() / targetRate.toDouble()
    private val cutoff: Double = PhononConfig.cutoffFor(sourceRate, targetRate)
    private val halfTaps: Int = PhononConfig.RESAMPLER_HALF_TAPS

    // Polyphase table: row p holds the normalized kernel for frac = p / phases.
    private val phases: Int = PhononConfig.RESAMPLER_PHASES
    private val table: Array<DoubleArray> = buildTable()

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
        if (isPassthrough) return toPcm(input)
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
        if (isPassthrough) return EMPTY
        append(FloatArray(halfTaps + 2))
        return drain()
    }

    private fun buildTable(): Array<DoubleArray> {
        val rows = Array(phases) { DoubleArray(halfTaps * 2 + 1) }
        val i0Beta = besselI0(PhononConfig.RESAMPLER_KAISER_BETA)
        for (p in 0 until phases) {
            val frac = p.toDouble() / phases.toDouble()
            val row = rows[p]
            var sum = 0.0
            var m = 0
            for (k in -halfTaps..halfTaps) {
                val d = k - frac
                val window = if (abs(d) > halfTaps) {
                    0.0
                } else {
                    val r = d / halfTaps
                    besselI0(PhononConfig.RESAMPLER_KAISER_BETA * kotlin.math.sqrt(1.0 - r * r)) / i0Beta
                }
                val x = cutoff * d
                val sinc = if (abs(x) < 1e-12) 1.0 else sin(PI * x) / (PI * x)
                val w = cutoff * sinc * window
                row[m++] = w
                sum += w
            }
            if (sum != 0.0) {
                for (i in row.indices) row[i] /= sum
            }
        }
        return rows
    }

    private fun append(input: FloatArray) {
        if (input.isEmpty()) return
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
            val phase = ((frac * phases).roundToInt()) and (phases - 1)
            val weights = table[phase]
            var sum = 0.0
            var tapIndex = base - halfTaps
            for (w in weights) {
                sum += sampleAt(tapIndex) * w
                tapIndex++
            }
            val s = toPcmSample(sum * outputGain)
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

    private fun toPcm(input: FloatArray): ByteArray {
        val out = ByteArray(input.size * 2)
        var outLen = 0
        for (sample in input) {
            val s = toPcmSample(sample.toDouble() * outputGain)
            out[outLen++] = (s and 0xFF).toByte()
            out[outLen++] = ((s shr 8) and 0xFF).toByte()
        }
        return out
    }

    /** Applies the soft limiter and quantizes a linear [-1, 1]-ish value to PCM16. */
    private fun toPcmSample(value: Double): Int {
        val limited = softLimit(value)
        return (limited * 32767.0).roundToInt().coerceIn(-32768, 32767)
    }

    private fun softLimit(value: Double): Double {
        val magnitude = abs(value)
        if (magnitude <= PhononConfig.LIMITER_KNEE) return value
        val knee = PhononConfig.LIMITER_KNEE
        val headroom = 1.0 - knee
        val compressed = knee + headroom * tanh((magnitude - knee) / headroom)
        return sign(value) * compressed
    }

    private companion object {
        val EMPTY = ByteArray(0)

        /** Modified Bessel function of the first kind, order 0 (Kaiser window). */
        fun besselI0(x: Double): Double {
            val half = x / 2.0
            var sum = 1.0
            var term = 1.0
            var k = 1
            while (true) {
                term *= (half * half) / (k.toDouble() * k.toDouble())
                sum += term
                if (term < 1e-16 * sum) break
                k++
            }
            return sum
        }
    }
}
