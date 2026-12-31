package com.psyche.kelivo.phonon

import kotlin.math.abs
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PhononConfigTest {

    @Test
    fun ratesAndModelDefaultsMatchTheBundledModelAndAudioSession() {
        assertEquals(24000, PhononConfig.SOURCE_RATE)
        assertEquals(16000, PhononConfig.TARGET_RATE)
        assertEquals(16000, PhononTtsEngine.TARGET_RATE)
        assertEquals("en", PhononConfig.LANG)
        assertEquals("4", PhononConfig.RAYON_THREADS)
        assertEquals("default", PhononConfig.VOICE)
    }

    @Test
    fun resamplerDesignIs49TapKaiserWithSpeechSafeCutoff() {
        assertEquals(24, PhononConfig.RESAMPLER_HALF_TAPS)
        assertEquals(49, PhononConfig.RESAMPLER_TAPS)
        assertEquals(1, PhononConfig.RESAMPLER_TAPS % 2)
        assertEquals(7.0, PhononConfig.RESAMPLER_KAISER_BETA, 0.0)
        assertEquals(0.93, PhononConfig.RESAMPLER_CUTOFF_SCALE, 0.0)
        assertEquals(128, PhononConfig.RESAMPLER_PHASES)
        // 24k -> 16k: min(1, 16/24) * 0.93 = 0.62
        assertEquals(0.62, PhononConfig.cutoffFor(24000, 16000), 1e-12)
        // 24k -> 48k: anti-imaging cutoff stays below the 12 kHz source Nyquist.
        assertEquals(0.93, PhononConfig.cutoffFor(24000, 48000), 1e-12)
        // 48k -> 16k: min(1, 16/48) * 0.93 = 0.31
        assertEquals(0.31, PhononConfig.cutoffFor(48000, 16000), 1e-12)
    }

    @Test
    fun outputGainAndLimiterStayWithinSafeHeadroom() {
        assertEquals(1.5, PhononConfig.OUTPUT_GAIN, 0.0)
        assertTrue(PhononConfig.LIMITER_KNEE in 0.8..0.95)
        // Model peaks measured at ~0.58 FS stay below the soft knee after gain.
        assertTrue(0.58 * PhononConfig.OUTPUT_GAIN < PhononConfig.LIMITER_KNEE)
    }

    @Test
    fun resamplerDefaultsFollowConfigGainAndPassthroughOnlyAtEqualRates() {
        val conversion = PhononResampler()
        assertFalse(conversion.isPassthrough)
        val passthrough = PhononResampler(PhononConfig.SOURCE_RATE, PhononConfig.SOURCE_RATE)
        assertTrue(passthrough.isPassthrough)

        // Default gain is applied: 0.5 * 1.5 = 0.75 FS -> 24575 PCM16.
        val pcm = passthrough.process(floatArrayOf(0.5f))
        val value = ((pcm[1].toInt() shl 8) or (pcm[0].toInt() and 0xFF)).toShort().toInt()
        assertTrue("expected ~24575, got $value", abs(value - 24575) <= 1)
    }

    @Test
    fun invalidResamplerArgumentsAreRejected() {
        val bad = listOf(
            { PhononResampler(0, 16000) },
            { PhononResampler(24000, 0) },
            { PhononResampler(24000, 16000, outputGain = 0.0) },
            { PhononResampler(24000, 16000, outputGain = Double.NaN) },
        )
        for (create in bad) {
            var threw = false
            try {
                create()
            } catch (_: IllegalArgumentException) {
                threw = true
            }
            assertTrue("expected IllegalArgumentException", threw)
        }
    }
}
