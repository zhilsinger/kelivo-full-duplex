package com.psyche.kelivo.phonon

/**
 * Shared Phonon CPU TTS output configuration.
 *
 * Kept as plain constants (no Android dependencies) so unit tests and
 * [PhononTtsEngine.statusMap] report exactly what production uses.
 *
 * Quality notes (measured host/unit-test evidence in `third_party/phonon/README.md`):
 * - Phonon emits 24 kHz mono float in [-1, 1]; the full-duplex AudioTrack runs
 *   at 16 kHz mono PCM16 (`USAGE_VOICE_COMMUNICATION`, shared AEC session).
 * - The previous 9-tap Hann resampler drooped 1.9 dB at 6 kHz, 3.6 dB at 7 kHz
 *   and only reached 9.4 dB attenuation at 9 kHz (aliasing into 7 kHz).
 * - 49-tap Kaiser-windowed sinc (beta 7.0, cutoff factor 0.93) measures flat to
 *   6 kHz, -1.4 dB at 7 kHz, -21 dB at 8 kHz and >70 dB above 9 kHz.
 * - The model output peaks around 0.58 full scale (RMS ~ -22 dBFS); a fixed
 *   1.5x gain lifts speech to a comfortable level without clipping. Values
 *   above a 0.9 soft knee are smoothly limited (tanh) to stay below full scale.
 */
object PhononConfig {
    const val SOURCE_RATE = 24000
    const val TARGET_RATE = 16000
    const val LANG = "en"
    const val RAYON_THREADS = "4"
    const val VOICE = "default"

    /** Fixed linear output gain applied before PCM16 conversion. */
    const val OUTPUT_GAIN = 1.5

    /** Soft-limiter knee (linear full-scale units) above which tanh limiting applies. */
    const val LIMITER_KNEE = 0.9

    /** 49 taps: -24..+24 source samples around the interpolation point. */
    const val RESAMPLER_HALF_TAPS = 24
    const val RESAMPLER_TAPS = RESAMPLER_HALF_TAPS * 2 + 1

    /** Kaiser window main-lobe/stopband tradeoff (~70 dB stopband). */
    const val RESAMPLER_KAISER_BETA = 7.0

    /**
     * Cutoff scale applied to `min(1, targetRate / sourceRate)`. 0.93 keeps
     * the 0-6 kHz speech band flat while pushing the transition edge below
     * the 8 kHz target Nyquist.
     */
    const val RESAMPLER_CUTOFF_SCALE = 0.93

    /** Precomputed polyphase table resolution (only exact phases are hit for 24k->16k). */
    const val RESAMPLER_PHASES = 128

    /** Effective normalized cutoff for a rate pair (half-amplitude frequency / sourceRate). */
    fun cutoffFor(sourceRate: Int, targetRate: Int): Double =
        minOf(1.0, targetRate.toDouble() / sourceRate.toDouble()) * RESAMPLER_CUTOFF_SCALE
}
