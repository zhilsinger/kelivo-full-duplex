package com.psyche.kelivo.phonon

import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.log10
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class PhononResamplerTest {

    private fun shorts(bytes: ByteArray): ShortArray {
        val bb = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
        val out = ShortArray(bytes.size / 2)
        for (i in out.indices) out[i] = bb.short
        return out
    }

    private fun tone(freq: Double, samples: Int, amplitude: Double = 0.5, rate: Int = 24000): FloatArray =
        FloatArray(samples) { i -> (amplitude * sin(2.0 * PI * freq * i / rate)).toFloat() }

    private fun rmsDbGain(
        freq: Double,
        sourceRate: Int = 24000,
        amplitude: Double = 0.5,
        margin: Int = 1000,
    ): Double {
        val resampler = PhononResampler(sourceRate, 16000)
        val out = shorts(
            resampler.process(tone(freq, sourceRate, amplitude, sourceRate)) + resampler.flush(),
        )
        var sumSquares = 0.0
        for (i in margin until out.size - margin) {
            val v = out[i] / 32767.0
            sumSquares += v * v
        }
        val outRms = sqrt(sumSquares / (out.size - 2 * margin))
        val inRms = amplitude / sqrt(2.0)
        return 20.0 * log10(outRms / inRms)
    }

    @Test
    fun constantSignalPassesThroughAtTargetLengthWithFixedGain() {
        val resampler = PhononResampler(24000, 16000)
        val input = FloatArray(4800) { 0.5f }
        val out = shorts(resampler.process(input) + resampler.flush())
        // 4800 source samples at 24 kHz = 200 ms = 3200 samples at 16 kHz.
        assertTrue("output length ${out.size} near 3200", abs(out.size - 3200) <= 4)
        // Default PhononConfig.OUTPUT_GAIN is 1.5: 0.5 * 1.5 = 0.75 FS = 24575.25.
        // Every fractional phase must hit the same value (unit DC per phase).
        for (i in 200 until out.size - 200) {
            assertTrue("sample $i = ${out[i]}", abs(out[i] - 24575) <= 1)
        }
        val steady = out.copyOfRange(400, out.size - 400)
        val min = steady.minOrNull()!!
        val max = steady.maxOrNull()!!
        assertTrue("phase ripple ${max - min} should be <= 1 code", max - min <= 1)
    }

    @Test
    fun speechPassbandIsFlatWithinTenthsOfADb() {
        // 49-tap Kaiser polyphase kernel: measured drop at 1-6 kHz is < 0.05 dB
        // (the old 9-tap Hann kernel drooped 1.9 dB at 6 kHz / 3.6 dB at 7 kHz).
        val expectedGainDb = 20.0 * log10(PhononConfig.OUTPUT_GAIN)
        for (freq in listOf(1000.0, 4000.0, 5000.0, 6000.0)) {
            val gainDb = rmsDbGain(freq)
            val droopDb = gainDb - expectedGainDb
            assertTrue(
                "tone ${freq.toInt()} Hz droop ${"%.3f".format(droopDb)} dB (gain ${"%.3f".format(gainDb)} dB)",
                abs(droopDb) < 0.15,
            )
        }
    }

    @Test
    fun sevenKhzTransitionBandIsGentlyAttenuated() {
        val expectedGainDb = 20.0 * log10(PhononConfig.OUTPUT_GAIN)
        val droopDb = rmsDbGain(7000.0) - expectedGainDb
        assertTrue(
            "7 kHz response ${"%.2f".format(droopDb)} dB should be about -1.4 dB",
            droopDb in -1.9..-0.9,
        )
    }

    @Test
    fun stopbandRejectsAliasingAboveSixyDb() {
        // Content above the 8 kHz target Nyquist must not fold back into the
        // speech band: measured -73 dB at 9 kHz, -88 dB at 10 kHz, -83 dB at
        // 11 kHz relative to the passband (old kernel: -9.4 dB at 9 kHz).
        val expectedGainDb = 20.0 * log10(PhononConfig.OUTPUT_GAIN)
        for (freq in listOf(9000.0, 10000.0, 11000.0)) {
            val attenuationDb = rmsDbGain(freq) - expectedGainDb
            assertTrue(
                "tone ${freq.toInt()} Hz attenuation ${"%.1f".format(attenuationDb)} dB",
                attenuationDb < -60.0,
            )
        }
    }

    @Test
    fun outputIsIndependentOfSourceChunkBoundaries() {
        val whole = PhononResampler(24000, 16000)
        val wholeBytes = whole.process(tone(440.0, 4800)) + whole.flush()

        val split = PhononResampler(24000, 16000)
        val src = tone(440.0, 4800)
        val pieces = listOf(0 until 1920, 1920 until 3840, 3840 until 4800)
        var splitBytes = ByteArray(0)
        for (range in pieces) {
            splitBytes += split.process(src.sliceArray(range))
        }
        splitBytes += split.flush()
        assertArrayEquals(wholeBytes, splitBytes)
    }

    @Test
    fun preservesToneFrequencyAcrossRateChange() {
        val rate = 16000
        val seconds = 1.0
        val resampler = PhononResampler(24000, rate)
        val out = shorts(resampler.process(tone(1000.0, (24000 * seconds).toInt())) + resampler.flush())
        var crossings = 0
        for (i in 1 until out.size) {
            if (out[i - 1] < 0 && out[i] >= 0) crossings++
        }
        assertTrue("zero crossings $crossings near 1000", abs(crossings - 1000) <= 8)
        assertTrue("output length ${out.size} near 16000", abs(out.size - 16000) <= 8)
    }

    @Test
    fun fortyEightToSixteenKhzPreservesSpeechAndRejectsAliases() {
        val out = shorts(
            PhononResampler(48000, 16000).let { r ->
                r.process(tone(3000.0, 48000, 0.5, 48000)) + r.flush()
            },
        )
        var crossings = 0
        for (i in 1 until out.size) {
            if (out[i - 1] < 0 && out[i] >= 0) crossings++
        }
        assertTrue("zero crossings $crossings near 3000", abs(crossings - 3000) <= 15)
        assertTrue("output length ${out.size} near 16000", abs(out.size - 16000) <= 8)

        val expectedGainDb = 20.0 * log10(PhononConfig.OUTPUT_GAIN)
        val attenuationDb = rmsDbGain(10000.0, sourceRate = 48000) - expectedGainDb
        assertTrue(
            "10 kHz attenuation ${"%.1f".format(attenuationDb)} dB at 48k->16k",
            attenuationDb < -50.0,
        )
    }

    @Test
    fun unityRateIsZeroLatencyPassthroughWithGain() {
        val resampler = PhononResampler(24000, 24000, outputGain = 1.0)
        assertTrue(resampler.isPassthrough)
        val input = floatArrayOf(0.0f, 0.25f, 0.5f, -0.25f, 0.0f)
        val bytes = resampler.process(input)
        assertEquals(input.size * 2, bytes.size)
        assertArrayEquals(
            shortArrayOf(0, 8192, 16384, -8192, 0),
            shorts(bytes),
        )
        assertEquals(0, resampler.flush().size)
    }

    @Test
    fun unityRateChunksStayByteIdentical() {
        val input = FloatArray(1000) { i -> (0.4 * sin(2.0 * PI * 321.0 * i / 24000.0)).toFloat() }
        val whole = PhononResampler(24000, 24000, outputGain = 1.0)
        val wholeBytes = whole.process(input)
        val split = PhononResampler(24000, 24000, outputGain = 1.0)
        var splitBytes = ByteArray(0)
        for (chunk in listOf(0 until 37, 37 until 500, 500 until 1000)) {
            splitBytes += split.process(input.sliceArray(chunk))
        }
        assertArrayEquals(wholeBytes, splitBytes)
        assertEquals(0, split.flush().size)
    }

    @Test
    fun softLimiterKeepsGainHeadroomWithoutHardClipping() {
        val resampler = PhononResampler(24000, 24000) // default outputGain = 1.5
        val inputs = floatArrayOf(0.0f, 0.2f, 0.5f, 0.6f, 0.7f, 0.9f, 4.0f, -4.0f)
        val out = shorts(resampler.process(inputs))
        assertEquals(0, out[0].toInt())
        // Below the 0.9 knee: linear *1.5.
        assertEquals((0.2 * 1.5 * 32767.0).roundToInt(), out[1].toInt())
        assertEquals((0.5 * 1.5 * 32767.0).roundToInt(), out[2].toInt())
        // Monotonic through the soft knee, never exceeding full scale.
        for (i in 1 until 6) {
            assertTrue("outputs must be non-decreasing: $i", out[i] >= out[i - 1])
        }
        assertTrue("0.6 input should remain below 32767: ${out[3]}", out[3] < out[4])
        assertTrue("0.7 input limited below FS: ${out[4]}", out[4].toInt() in 32000 until 32767)
        // Extreme overdrive saturates smoothly at (but never past) full scale.
        assertEquals(32767, out[6].toInt())
        assertEquals(-32767, out[7].toInt())
    }

    @Test
    fun attenuatesContentAboveTargetNyquist() {
        val resampler = PhononResampler(24000, 16000)
        // 10 kHz is above the 8 kHz Nyquist of the 16 kHz target; the low-pass
        // stage must suppress it rather than alias it into the speech band.
        val out = shorts(resampler.process(tone(10000.0, 24000)) + resampler.flush())
        var sumSquares = 0.0
        for (i in 400 until out.size - 400) {
            val v = out[i] / 32767.0
            sumSquares += v * v
        }
        val rms = sqrt(sumSquares / (out.size - 800))
        val inputRms = 0.5 / sqrt(2.0)
        assertTrue("attenuated rms=$rms (input $inputRms)", rms < inputRms * 0.002)
    }

    @Test
    fun preservesSpeechBandTone() {
        val resampler = PhononResampler(24000, 16000)
        val out = shorts(resampler.process(tone(3000.0, 24000)) + resampler.flush())
        var sumSquares = 0.0
        for (i in 400 until out.size - 400) {
            val v = out[i] / 32767.0
            sumSquares += v * v
        }
        val rms = sqrt(sumSquares / (out.size - 800))
        val inputRms = 0.5 / sqrt(2.0)
        val gain = rms / inputRms
        assertTrue("passband gain=$gain should be ~${PhononConfig.OUTPUT_GAIN}", abs(gain - 1.5) < 0.02)
    }

    @Test
    fun clampsOutOfRangeInput() {
        val resampler = PhononResampler(24000, 16000)
        val out = shorts(resampler.process(FloatArray(480) { 4.0f }) + resampler.flush())
        assertEquals(32767, out[out.size / 2].toInt())
    }
}
