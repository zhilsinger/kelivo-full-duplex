package com.ashrafksalim.flutter_auto_echo_cancellation_websocket

import android.media.*
import android.media.audiofx.AcousticEchoCanceler
import android.media.audiofx.NoiseSuppressor
import android.media.audiofx.AutomaticGainControl
import android.os.Build
import android.os.Process
import java.util.concurrent.atomic.AtomicLong
import kotlin.concurrent.thread
import kotlin.math.sqrt

/**
 * AudioEngine handles audio capture and playback with native AEC.
 * 
 * Uses AudioRecord with VOICE_COMMUNICATION source and AcousticEchoCanceler
 * to provide echo cancellation. Both input and output share the same audio
 * session ID to enable proper AEC correlation.
 *
 * Playback is paced through a [PlaybackBuffer] jitter/prebuffer stage:
 * - AudioTrack is not started until the prebuffer gate has enough audio (or
 *   its short timeout elapses), so the first 80 ms Phonon chunk does not start
 *   playback starved.
 * - The playback thread blocks on the buffer condition variable and writes
 *   fixed 20 ms frames with a write-all loop instead of polling every 5 ms and
 *   pushing whole variable-size synthesis chunks.
 * - clearPlaybackBuffer() bumps the buffer's flush epoch; the playback thread
 *   wakes, pauses and flushes the AudioTrack, and discards stale speech
 *   (barge-in) without playing queued audio.
 * - Speaker mute clears/drops queued audio; unmuting resumes on new audio.
 *
 * Output attributes stay `USAGE_VOICE_COMMUNICATION` / `CONTENT_TYPE_SPEECH`
 * on the shared AudioRecord session ID: Android's platform AEC only cancels
 * app playback routed as voice communication on that session.
 */
class AudioEngine {
    
    companion object {
        const val SAMPLE_RATE = 16000
        const val CHANNEL_CONFIG_IN = AudioFormat.CHANNEL_IN_MONO
        const val CHANNEL_CONFIG_OUT = AudioFormat.CHANNEL_OUT_MONO
        const val AUDIO_FORMAT = AudioFormat.ENCODING_PCM_16BIT

        /**
         * Minimum AudioTrack buffer depth to hold: 250 ms of 16 kHz mono PCM16
         * (8000 bytes), or the device's 2x min buffer size if larger. Deep
         * enough to bridge synthesis chunk gaps and fixed-frame write jitter.
         */
        const val PLAYBACK_TRACK_BUFFER_MILLIS = 250
    }
    
    private var audioRecord: AudioRecord? = null
    private var audioTrack: AudioTrack? = null
    private var acousticEchoCanceler: AcousticEchoCanceler? = null
    private var noiseSuppressor: NoiseSuppressor? = null
    private var automaticGainControl: AutomaticGainControl? = null
    
    @Volatile
    private var isRunning = false
    @Volatile
    private var isMuted = false
    @Volatile
    private var isSpeakerMuted = false
    private var captureThread: Thread? = null
    private var playbackThread: Thread? = null
    
    // Playback jitter/prebuffer stage (replaces the old 5 ms polled queue)
    private var playbackBuffer: PlaybackBuffer? = null
    private var audioTrackBufferBytes: Int = 0
    private var audioTrackMinBufferBytes: Int = 0
    
    // Configuration
    private var sampleRate: Int = SAMPLE_RATE
    private var enableNoiseSuppression: Boolean = true
    private var enableAutoGainControl: Boolean = true
    
    // Callbacks
    var onAudioCaptured: ((ByteArray) -> Unit)? = null
    var onAudioLevel: ((Float, Boolean) -> Unit)? = null
    var onAECStatus: ((Boolean, Boolean, String?) -> Unit)? = null
    
    // Audio session ID
    private var audioSessionId: Int = 0

    // Playback diagnostics surfaced via getAudioInfo()
    private val playbackFlushes = AtomicLong(0)
    private val playbackWriteErrors = AtomicLong(0)
    private val playbackDroppedBytes = AtomicLong(0)
    private val playbackPlayCalls = AtomicLong(0)
    
    /**
     * Initialize the audio engine with optional configuration
     */
    fun initialize(
        sampleRate: Int = SAMPLE_RATE,
        enableNoiseSuppression: Boolean = true,
        enableAutoGainControl: Boolean = true
    ) {
        this.sampleRate = sampleRate
        this.enableNoiseSuppression = enableNoiseSuppression
        this.enableAutoGainControl = enableAutoGainControl
        
        // Create AudioRecord with VOICE_COMMUNICATION source
        // This is KEY for AEC to work properly
        val minBufferSize = AudioRecord.getMinBufferSize(
            sampleRate,
            CHANNEL_CONFIG_IN,
            AUDIO_FORMAT
        )
        
        audioRecord = AudioRecord(
            MediaRecorder.AudioSource.VOICE_COMMUNICATION,  // KEY: Enables AEC
            sampleRate,
            CHANNEL_CONFIG_IN,
            AUDIO_FORMAT,
            minBufferSize * 2
        )
        
        audioSessionId = audioRecord!!.audioSessionId
        
        // Enable Acoustic Echo Canceler if available
        val aecAvailable = AcousticEchoCanceler.isAvailable()
        if (aecAvailable) {
            try {
                acousticEchoCanceler = AcousticEchoCanceler.create(audioSessionId)
                acousticEchoCanceler?.enabled = true
                println("[AudioEngine] AEC enabled (session: $audioSessionId)")
                onAECStatus?.invoke(true, true, "AcousticEchoCanceler")
            } catch (e: Exception) {
                println("[AudioEngine] Failed to create AEC: ${e.message}")
                onAECStatus?.invoke(false, true, null)
            }
        } else {
            println("[AudioEngine] AEC not available on this device")
            onAECStatus?.invoke(false, false, null)
        }
        
        // Enable Noise Suppressor if available and requested
        if (enableNoiseSuppression && NoiseSuppressor.isAvailable()) {
            try {
                noiseSuppressor = NoiseSuppressor.create(audioSessionId)
                noiseSuppressor?.enabled = true
                println("[AudioEngine] Noise suppressor enabled")
            } catch (e: Exception) {
                println("[AudioEngine] Failed to create noise suppressor: ${e.message}")
            }
        }
        
        // Enable Automatic Gain Control if available and requested
        if (enableAutoGainControl && AutomaticGainControl.isAvailable()) {
            try {
                automaticGainControl = AutomaticGainControl.create(audioSessionId)
                automaticGainControl?.enabled = true
                println("[AudioEngine] AGC enabled")
            } catch (e: Exception) {
                println("[AudioEngine] Failed to create AGC: ${e.message}")
            }
        }
        
        // Create AudioTrack with same session ID for AEC correlation.
        // Keep USAGE_VOICE_COMMUNICATION so platform AEC cancels this output.
        val minTrackBuffer = AudioTrack.getMinBufferSize(
            sampleRate,
            CHANNEL_CONFIG_OUT,
            AUDIO_FORMAT
        )
        audioTrackMinBufferBytes = if (minTrackBuffer > 0) minTrackBuffer else 0
        val targetBytes = (sampleRate.toLong() * PlaybackBuffer.BYTES_PER_SAMPLE *
            PLAYBACK_TRACK_BUFFER_MILLIS / 1000L).toInt()
        val playBufferSize = maxOf(
            if (minTrackBuffer > 0) minTrackBuffer * 2 else targetBytes,
            targetBytes,
        )
        audioTrackBufferBytes = playBufferSize
        
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
            val audioAttributes = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                .build()
            
            val audioFormat = AudioFormat.Builder()
                .setSampleRate(sampleRate)
                .setChannelMask(CHANNEL_CONFIG_OUT)
                .setEncoding(AUDIO_FORMAT)
                .build()
            
            audioTrack = AudioTrack(
                audioAttributes,
                audioFormat,
                playBufferSize,
                AudioTrack.MODE_STREAM,
                audioSessionId  // KEY: Same session ID for AEC
            )
        } else {
            @Suppress("DEPRECATION")
            audioTrack = AudioTrack(
                AudioManager.STREAM_VOICE_CALL,
                sampleRate,
                CHANNEL_CONFIG_OUT,
                AUDIO_FORMAT,
                playBufferSize,
                AudioTrack.MODE_STREAM,
                audioSessionId
            )
        }

        playbackBuffer = PlaybackBuffer(sampleRate = sampleRate)
        
        println(
            "[AudioEngine] Initialized with session ID: $audioSessionId " +
                "(track buffer ${playBufferSize}B = " +
                "${playBufferSize * 1000 / (sampleRate * 2)}ms, " +
                "min=${audioTrackMinBufferBytes}B, " +
                "prebuffer=${PlaybackBuffer.DEFAULT_PREBUFFER_MILLIS}ms, " +
                "frame=${PlaybackBuffer.DEFAULT_FRAME_MILLIS}ms)"
        )
    }
    
    /**
     * Start audio capture and playback
     */
    fun start() {
        if (isRunning) return
        isRunning = true
        if (playbackBuffer == null || playbackBuffer?.isClosed() == true) {
            playbackBuffer = PlaybackBuffer(sampleRate = sampleRate)
        }
        
        // Start recording
        audioRecord?.startRecording()
        
        // NOTE: AudioTrack.play() is intentionally NOT called here. The
        // playback thread starts it once the prebuffer gate delivers the first
        // frame, so playback never begins starved on an 80 ms first chunk.
        
        // Capture thread
        captureThread = thread(name = "AudioCapture") {
            Process.setThreadPriority(Process.THREAD_PRIORITY_AUDIO)
            
            val bufferSize = (sampleRate * 2 * 20) / 1000  // 20ms at sample rate, 16-bit mono
            val buffer = ByteArray(bufferSize)
            
            while (isRunning) {
                if (isMuted) {
                    Thread.sleep(10)
                    continue
                }
                
                val bytesRead = audioRecord?.read(buffer, 0, bufferSize) ?: 0
                
                if (bytesRead > 0) {
                    val audioData = buffer.copyOf(bytesRead)
                    onAudioCaptured?.invoke(audioData)
                    
                    // Calculate audio level
                    val level = calculateAudioLevel(audioData, audioData.size)
                    onAudioLevel?.invoke(level, true)
                }
            }
        }
        
        // Playback thread
        playbackThread = thread(name = "AudioPlayback") {
            Process.setThreadPriority(Process.THREAD_PRIORITY_AUDIO)
            runPlaybackLoop()
        }
        
        println("[AudioEngine] Started")
    }

    /**
     * Playback loop: blocks on the [PlaybackBuffer] condition variable, writes
     * fixed frames with a write-all loop, and owns AudioTrack play/pause/flush
     * transitions (including barge-in clears via the flush epoch).
     */
    private fun runPlaybackLoop() {
        val buffer = playbackBuffer ?: return
        val track = audioTrack ?: return
        val scratch = ByteArray(buffer.frameBytes)
        var flushedEpoch = buffer.currentEpoch()
        var playing = false

        while (isRunning) {
            val result = buffer.readFrame(scratch, flushedEpoch)
            when (result.status) {
                PlaybackBuffer.ReadStatus.CLOSED -> break
                PlaybackBuffer.ReadStatus.FLUSHED -> {
                    flushedEpoch = result.flushEpoch
                    if (pauseAndFlush(track, playing)) playbackFlushes.incrementAndGet()
                    playing = false
                }
                PlaybackBuffer.ReadStatus.IDLE -> {
                    // Stay in the playing state: the AudioTrack still holds
                    // queued write-ahead audio; pausing/flushing here would
                    // truncate the tail. readFrame() re-arms prebuffering.
                }
                PlaybackBuffer.ReadStatus.FRAME -> {
                    if (result.flushEpoch != flushedEpoch) {
                        if (pauseAndFlush(track, playing)) playbackFlushes.incrementAndGet()
                        playing = false
                        flushedEpoch = result.flushEpoch
                    }
                    if (result.bytes <= 0) continue
                    if (!playing) {
                        if (track.playState != AudioTrack.PLAYSTATE_PLAYING) {
                            track.play()
                            playbackPlayCalls.incrementAndGet()
                        }
                        playing = true
                    }
                    if (writeAll(track, scratch, result.bytes)) {
                        val level = calculateAudioLevel(scratch, result.bytes)
                        onAudioLevel?.invoke(level, false)
                    } else if (isRunning) {
                        // Write failed (e.g. track stopped): avoid a hot spin.
                        Thread.sleep(10)
                    }
                }
            }
        }
        // Do not pause/stop the track here; stop() owns teardown and joins this
        // thread before stopping/flushing the AudioTrack.
    }

    private fun pauseAndFlush(track: AudioTrack, playing: Boolean): Boolean {
        var flushed = false
        try {
            if (playing || track.playState == AudioTrack.PLAYSTATE_PLAYING) {
                if (track.playState == AudioTrack.PLAYSTATE_PLAYING) {
                    track.pause()
                }
                if (track.playState == AudioTrack.PLAYSTATE_PAUSED) {
                    track.flush()
                    flushed = true
                }
            }
        } catch (_: Throwable) {
        }
        return flushed
    }

    /** Writes [length] bytes with a blocking write-all loop; true when complete. */
    private fun writeAll(track: AudioTrack, data: ByteArray, length: Int): Boolean {
        var offset = 0
        while (offset < length) {
            val written = try {
                track.write(data, offset, length - offset, AudioTrack.WRITE_BLOCKING)
            } catch (_: Throwable) {
                -1
            }
            if (written <= 0) {
                playbackWriteErrors.incrementAndGet()
                return false
            }
            offset += written
        }
        return true
    }
    
    /**
     * Stop audio capture and playback
     */
    fun stop() {
        isRunning = false
        playbackBuffer?.close()
        
        captureThread?.join(1000)
        playbackThread?.join(1000)
        
        try {
            audioRecord?.stop()
        } catch (_: Throwable) {
        }
        try {
            val track = audioTrack
            if (track != null) {
                if (track.playState == AudioTrack.PLAYSTATE_PLAYING) {
                    track.pause()
                }
                if (track.playState == AudioTrack.PLAYSTATE_PAUSED) {
                    track.flush()
                    track.stop()
                }
            }
        } catch (_: Throwable) {
        }
        
        println("[AudioEngine] Stopped")
    }
    
    /**
     * Mute/unmute microphone
     */
    fun setMicrophoneMuted(muted: Boolean) {
        isMuted = muted
        println("[AudioEngine] Microphone muted: $muted")
    }
    
    /**
     * Mute/unmute speaker
     */
    fun setSpeakerMuted(muted: Boolean) {
        isSpeakerMuted = muted
        if (muted) {
            // Barge-in/speaker-off: drop queued speech and flush the track.
            playbackBuffer?.clear()
        }
        println("[AudioEngine] Speaker muted: $muted")
    }
    
    /**
     * Enqueue audio data for playback. Dropped while the speaker is muted or
     * before initialize/start.
     */
    fun enqueueAudioForPlayback(data: ByteArray) {
        if (data.isEmpty()) return
        if (isSpeakerMuted) {
            playbackDroppedBytes.addAndGet(data.size.toLong())
            return
        }
        val buffer = playbackBuffer ?: run {
            playbackDroppedBytes.addAndGet(data.size.toLong())
            return
        }
        buffer.enqueue(data)
        // Close the race where mute is toggled while enqueue is running.
        if (isSpeakerMuted) buffer.clear()
    }
    
    /**
     * Clear the playback buffer (barge-in/stop speaking). Discards queued
     * audio and wakes the playback thread to pause+flush the AudioTrack.
     */
    fun clearPlaybackBuffer() {
        playbackBuffer?.clear()
        println("[AudioEngine] Playback buffer cleared")
    }
    
    /**
     * Get audio info
     */
    fun getAudioInfo(): Map<String, Any> {
        val stats = playbackBuffer?.stats()
        return mapOf(
            "sampleRate" to sampleRate,
            "channels" to 1,
            "bytesPerSample" to 2,
            "isRunning" to isRunning,
            "isMuted" to isMuted,
            "isSpeakerMuted" to isSpeakerMuted,
            "audioSessionId" to audioSessionId,
            "aecEnabled" to (acousticEchoCanceler?.enabled ?: false),
            "aecAvailable" to AcousticEchoCanceler.isAvailable(),
            "nsEnabled" to (noiseSuppressor?.enabled ?: false),
            "agcEnabled" to (automaticGainControl?.enabled ?: false),
            "audioTrackBufferBytes" to audioTrackBufferBytes,
            "audioTrackMinBufferBytes" to audioTrackMinBufferBytes,
            "playbackPrebufferMs" to PlaybackBuffer.DEFAULT_PREBUFFER_MILLIS,
            "playbackPrebufferTimeoutMs" to PlaybackBuffer.DEFAULT_PREBUFFER_TIMEOUT_MILLIS,
            "playbackFrameMs" to PlaybackBuffer.DEFAULT_FRAME_MILLIS,
            "playbackTrackBufferMs" to PLAYBACK_TRACK_BUFFER_MILLIS,
            "playbackBufferedBytes" to (stats?.bufferedBytes ?: 0),
            "playbackEnqueuedBytes" to (stats?.enqueuedBytes ?: 0L),
            "playbackDeliveredBytes" to (stats?.deliveredBytes ?: 0L),
            "playbackFrames" to (stats?.framesDelivered ?: 0L),
            "playbackUnderruns" to (stats?.underruns ?: 0L),
            "playbackIdleEvents" to (stats?.idleEvents ?: 0L),
            "playbackFlushes" to playbackFlushes.get(),
            "playbackPlayCalls" to playbackPlayCalls.get(),
            "playbackWriteErrors" to playbackWriteErrors.get(),
            "playbackDroppedBytes" to playbackDroppedBytes.get(),
            "playbackFlushEpoch" to (stats?.flushEpoch ?: 0L)
        )
    }
    
    /**
     * Check if AEC is available
     */
    fun isAECAvailable(): Boolean {
        return AcousticEchoCanceler.isAvailable()
    }
    
    /**
     * Release all resources
     */
    fun dispose() {
        stop()
        playbackBuffer?.close()
        
        acousticEchoCanceler?.release()
        noiseSuppressor?.release()
        automaticGainControl?.release()
        audioRecord?.release()
        audioTrack?.release()
        
        acousticEchoCanceler = null
        noiseSuppressor = null
        automaticGainControl = null
        audioRecord = null
        audioTrack = null
        playbackBuffer = null
        
        println("[AudioEngine] Disposed")
    }
    
    /**
     * Calculate audio level from PCM data
     */
    private fun calculateAudioLevel(data: ByteArray, length: Int = data.size): Float {
        val samples = length / 2
        if (samples <= 0) return 0f
        var sum = 0.0
        
        for (i in 0 until samples) {
            val sample = ((data[i * 2 + 1].toInt() shl 8) or (data[i * 2].toInt() and 0xFF)).toShort()
            sum += sample.toDouble() * sample.toDouble()
        }
        
        val rms = sqrt(sum / samples)
        return (rms / 32768.0 * 10).toFloat().coerceIn(0f, 1f)
    }
}
