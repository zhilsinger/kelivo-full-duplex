package com.psyche.kelivo.phonon

import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.abs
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

    @Test
    fun constantSignalPassesThroughAtTargetLength() {
        val resampler = PhononResampler(24000, 16000)
        val input = FloatArray(4800) { 0.5f }
        val out = shorts(resampler.process(input) + resampler.flush())
        // 4800 source samples at 24 kHz = 200 ms = 3200 samples at 16 kHz.
        assertTrue("output length ${out.size} near 3200", abs(out.size - 3200) <= 4)
        // Steady-state middle should equal 0.5 * 32767 = 16383.5.
        for (i in 200 until out.size - 200) {
            assertTrue("sample $i = ${out[i]}", abs(out[i] - 16384) <= 20)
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
        assertTrue("attenuated rms=$rms (input $inputRms)", rms < inputRms * 0.2)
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
        assertTrue("passband rms=$rms (input $inputRms)", rms > inputRms * 0.75)
    }

    @Test
    fun clampsOutOfRangeInput() {
        val resampler = PhononResampler(24000, 16000)
        val out = shorts(resampler.process(FloatArray(480) { 4.0f }) + resampler.flush())
        assertEquals(32767, out[out.size / 2].toInt())
    }
}
