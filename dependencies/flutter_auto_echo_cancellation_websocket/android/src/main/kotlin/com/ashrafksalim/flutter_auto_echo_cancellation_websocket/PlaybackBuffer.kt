package com.ashrafksalim.flutter_auto_echo_cancellation_websocket

import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock

/**
 * Pure-Kotlin jitter/prebuffer buffer for the [AudioEngine] playback thread.
 *
 * Why this exists: the previous playback loop polled a `ConcurrentLinkedQueue`
 * every 5 ms and wrote each whole synthesis chunk as it arrived. Phonon's first
 * chunk is only 80 ms, chunks vary from 80 ms to ~1.3 s, and an empty 5 ms poll
 * means the AudioTrack can start starved, then receive large uneven writes —
 * audible as clicks/choppiness/underruns. This class adds:
 *
 * - a prebuffer gate (default 120 ms, or 80 ms timeout after the first bytes
 *   arrive so slow synthesis does not add unbounded latency),
 * - fixed 20 ms frame reads so the AudioTrack is fed evenly (a partial even
 *   tail is emitted after a short starvation grace so the last words are not
 *   cut off),
 * - an odd-byte carry so PCM16 sample alignment survives any odd-length write,
 * - condition-variable waits (no polling) and a flush epoch: [clear] discards
 *   queued audio and increments the epoch so [AudioEngine] can pause+flush the
 *   AudioTrack on barge-in instead of playing stale speech,
 * - an idle state after [idleTimeoutMillis] of no audio that re-arms the
 *   prebuffer gate for the next utterance,
 * - counters (underruns, idle events, frames, bytes) surfaced via
 *   `AudioEngine.getAudioInfo()` for on-device diagnosis.
 *
 * Thread-safe: [enqueue]/[clear]/[close] may be called from any thread while
 * the playback thread blocks in [readFrame]. No Android dependencies, so the
 * whole state machine is unit-testable on the JVM.
 */
class PlaybackBuffer(
    val sampleRate: Int = DEFAULT_SAMPLE_RATE,
    val frameMillis: Int = DEFAULT_FRAME_MILLIS,
    val prebufferMillis: Int = DEFAULT_PREBUFFER_MILLIS,
    val prebufferTimeoutMillis: Int = DEFAULT_PREBUFFER_TIMEOUT_MILLIS,
    val idleTimeoutMillis: Int = DEFAULT_IDLE_TIMEOUT_MILLIS,
    initialCapacityMillis: Int = DEFAULT_INITIAL_CAPACITY_MILLIS,
    private val nanoTime: () -> Long = { System.nanoTime() },
) {
    enum class ReadStatus {
        /** [ReadResult.bytes] of PCM16LE audio is in the caller's buffer. */
        FRAME,

        /** [clear] bumped the flush epoch; the caller should flush its sink. */
        FLUSHED,

        /** Playback starved for [idleTimeoutMillis]; prebuffer is re-armed. */
        IDLE,

        /** [close] was called. */
        CLOSED,
    }

    data class ReadResult(
        val status: ReadStatus,
        val bytes: Int = 0,
        val flushEpoch: Long = 0L,
    )

    data class Stats(
        val bufferedBytes: Int,
        val hasCarryByte: Boolean,
        val flushEpoch: Long,
        val enqueuedBytes: Long,
        val deliveredBytes: Long,
        val framesDelivered: Long,
        val underruns: Long,
        val idleEvents: Long,
        val closed: Boolean,
    )

    init {
        require(sampleRate > 0) { "sampleRate must be positive" }
        require(frameMillis > 0) { "frameMillis must be positive" }
        require(prebufferMillis > 0) { "prebufferMillis must be positive" }
        require(prebufferTimeoutMillis >= 0) { "prebufferTimeoutMillis must be >= 0" }
        require(idleTimeoutMillis >= 0) { "idleTimeoutMillis must be >= 0" }
        require(initialCapacityMillis > 0) { "initialCapacityMillis must be positive" }
    }

    /** Fixed PCM16 frame size handed to `AudioTrack.write` (always even). */
    val frameBytes: Int = evenBytes(sampleRate, frameMillis)

    /** Bytes buffered before playback may begin. */
    val prebufferBytes: Int = evenBytes(sampleRate, prebufferMillis)

    private val prebufferTimeoutNanos: Long = prebufferTimeoutMillis * 1_000_000L
    private val idleTimeoutNanos: Long = idleTimeoutMillis * 1_000_000L

    private val lock = ReentrantLock()
    private val changed = lock.newCondition()

    private var ring = ByteArray(maxOf(frameBytes * 2, evenBytes(sampleRate, initialCapacityMillis)))
    private var head = 0
    private var count = 0
    private var pendingByte = -1

    private var closed = false
    private var flushEpoch = 0L
    private var awaitingPrebuffer = true
    private var firstBufferedAtNanos = -1L
    private var underrunEpisode = false

    private var enqueuedBytes = 0L
    private var deliveredBytes = 0L
    private var framesDelivered = 0L
    private var underruns = 0L
    private var idleEvents = 0L

    /**
     * Appends PCM16LE bytes. Any trailing odd byte is carried and paired with
     * the first byte of the next [enqueue], so sample alignment is preserved
     * regardless of chunk boundaries. Dropped while muted/closed by the caller.
     */
    fun enqueue(data: ByteArray) {
        if (data.isEmpty()) return
        lock.withLock {
            if (closed) return
            var index = 0
            if (pendingByte >= 0) {
                appendByte(pendingByte)
                appendByte(data[0].toInt() and 0xFF)
                enqueuedBytes += 2L
                pendingByte = -1
                index = 1
            }
            val remaining = data.size - index
            val pairBytes = remaining - (remaining % 2)
            if (pairBytes > 0) {
                appendBytes(data, index, pairBytes)
                enqueuedBytes += pairBytes.toLong()
                index += pairBytes
            }
            if (index < data.size) {
                pendingByte = data[index].toInt() and 0xFF
            }
            if (count > 0 && firstBufferedAtNanos < 0) firstBufferedAtNanos = nanoTime()
            changed.signalAll()
        }
    }

    /**
     * Discards queued audio and increments the flush epoch. A playback thread
     * blocked in [readFrame] wakes with [ReadStatus.FLUSHED] so it can
     * pause+flush the AudioTrack; a new prebuffer cycle starts on next audio.
     */
    fun clear() {
        lock.withLock {
            head = 0
            count = 0
            pendingByte = -1
            flushEpoch++
            awaitingPrebuffer = true
            firstBufferedAtNanos = -1L
            underrunEpisode = false
            changed.signalAll()
        }
    }

    /** Releases any blocked [readFrame] with [ReadStatus.CLOSED]. */
    fun close() {
        lock.withLock {
            closed = true
            changed.signalAll()
        }
    }

    fun currentEpoch(): Long = lock.withLock { flushEpoch }

    fun isClosed(): Boolean = lock.withLock { closed }

    fun bufferedBytes(): Int = lock.withLock { count }

    fun stats(): Stats = lock.withLock {
        Stats(
            bufferedBytes = count,
            hasCarryByte = pendingByte >= 0,
            flushEpoch = flushEpoch,
            enqueuedBytes = enqueuedBytes,
            deliveredBytes = deliveredBytes,
            framesDelivered = framesDelivered,
            underruns = underruns,
            idleEvents = idleEvents,
            closed = closed,
        )
    }

    /**
     * Blocks until one fixed frame (or, after a starvation grace, an even
     * partial tail) is available, or until the buffer is cleared/closed/timed
     * out. [out] must hold at least [frameBytes]. [flushedEpoch] is the last
     * epoch the caller flushed its sink for; if the buffer's epoch differs a
     * [ReadStatus.FLUSHED] result is returned before any audio from the new
     * epoch is delivered.
     */
    fun readFrame(out: ByteArray, flushedEpoch: Long): ReadResult {
        require(out.size >= frameBytes) { "out buffer ${out.size} < frameBytes $frameBytes" }
        lock.withLock {
            while (true) {
                if (closed) return ReadResult(ReadStatus.CLOSED, flushEpoch = flushEpoch)
                if (flushEpoch != flushedEpoch) {
                    return ReadResult(ReadStatus.FLUSHED, flushEpoch = flushEpoch)
                }
                val now = nanoTime()
                if (awaitingPrebuffer) {
                    if (count >= prebufferBytes) {
                        awaitingPrebuffer = false
                    } else if (count >= 2) {
                        if (firstBufferedAtNanos < 0) firstBufferedAtNanos = now
                        val elapsed = now - firstBufferedAtNanos
                        if (elapsed >= prebufferTimeoutNanos) {
                            awaitingPrebuffer = false
                        } else {
                            awaitNanos(prebufferTimeoutNanos - elapsed)
                            continue
                        }
                    } else {
                        awaitIndefinitely()
                        continue
                    }
                }

                if (count >= frameBytes) {
                    copyOut(out, frameBytes)
                    return ReadResult(ReadStatus.FRAME, frameBytes, flushEpoch)
                }

                if (count >= 2) {
                    // Starved mid-frame: give the stream a short grace to finish
                    // the frame, then emit the remaining even samples as a tail.
                    if (!underrunEpisode) {
                        underrunEpisode = true
                        underruns++
                    }
                    val deadline = nanoTime() + prebufferTimeoutNanos
                    while (count < frameBytes && !closed && flushEpoch == flushedEpoch) {
                        val remaining = deadline - nanoTime()
                        if (remaining <= 0) break
                        awaitNanos(remaining)
                    }
                    if (closed) return ReadResult(ReadStatus.CLOSED, flushEpoch = flushEpoch)
                    if (flushEpoch != flushedEpoch) {
                        return ReadResult(ReadStatus.FLUSHED, flushEpoch = flushEpoch)
                    }
                    val tailBytes = minOf(count, frameBytes) and 1.inv()
                    if (tailBytes >= 2) {
                        copyOut(out, tailBytes)
                        return ReadResult(ReadStatus.FRAME, tailBytes, flushEpoch)
                    }
                    continue
                }

                // Buffered audio is empty after playback started: count one
                // underrun per starvation episode and wait for more audio or
                // the idle timeout. The AudioTrack keeps playing its queued
                // write-ahead audio while we wait; no pause/flush happens here.
                if (!underrunEpisode) {
                    underrunEpisode = true
                    underruns++
                }
                val deadline = nanoTime() + idleTimeoutNanos
                while (count < 2 && !closed && flushEpoch == flushedEpoch) {
                    val remaining = deadline - nanoTime()
                    if (remaining <= 0) break
                    awaitNanos(remaining)
                }
                if (closed) return ReadResult(ReadStatus.CLOSED, flushEpoch = flushEpoch)
                if (flushEpoch != flushedEpoch) {
                    return ReadResult(ReadStatus.FLUSHED, flushEpoch = flushEpoch)
                }
                if (count >= 2) continue
                idleEvents++
                awaitingPrebuffer = true
                firstBufferedAtNanos = -1L
                return ReadResult(ReadStatus.IDLE, flushEpoch = flushEpoch)
            }
        }
    }

    private fun appendByte(value: Int) {
        ensureCapacity(count + 1)
        ring[(head + count) % ring.size] = value.toByte()
        count++
    }

    private fun appendBytes(source: ByteArray, offset: Int, length: Int) {
        ensureCapacity(count + length)
        var written = 0
        var writeIndex = (head + count) % ring.size
        while (written < length) {
            val chunk = minOf(length - written, ring.size - writeIndex)
            System.arraycopy(source, offset + written, ring, writeIndex, chunk)
            written += chunk
            writeIndex = (writeIndex + chunk) % ring.size
        }
        count += length
    }

    private fun ensureCapacity(needed: Int) {
        if (needed <= ring.size) return
        var capacity = ring.size
        while (capacity < needed) capacity *= 2
        val grown = ByteArray(capacity)
        if (count > 0) {
            val first = minOf(count, ring.size - head)
            System.arraycopy(ring, head, grown, 0, first)
            if (first < count) {
                System.arraycopy(ring, 0, grown, first, count - first)
            }
        }
        ring = grown
        head = 0
    }

    private fun copyOut(out: ByteArray, length: Int) {
        val first = minOf(length, ring.size - head)
        System.arraycopy(ring, head, out, 0, first)
        if (first < length) {
            System.arraycopy(ring, 0, out, first, length - first)
        }
        head = (head + length) % ring.size
        count -= length
        if (count == 0) head = 0
        deliveredBytes += length
        framesDelivered++
        // A full frame means streaming recovered from any starvation episode;
        // a partial tail keeps the episode open so a following empty wait does
        // not double-count the same underrun before IDLE.
        if (length >= frameBytes) underrunEpisode = false
    }

    private fun awaitIndefinitely() {
        try {
            changed.await()
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
        }
    }

    private fun awaitNanos(nanos: Long) {
        if (nanos <= 0L) return
        try {
            changed.awaitNanos(nanos)
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
        }
    }

    companion object {
        const val DEFAULT_SAMPLE_RATE = 16000
        const val BYTES_PER_SAMPLE = 2

        /** Fixed write frame: 20 ms at 16 kHz = 640 bytes. */
        const val DEFAULT_FRAME_MILLIS = 20

        /** Prebuffer target before the AudioTrack is started/written. */
        const val DEFAULT_PREBUFFER_MILLIS = 120

        /** Maximum wait for the prebuffer target once bytes start arriving. */
        const val DEFAULT_PREBUFFER_TIMEOUT_MILLIS = 80

        /** Silence after which playback reports IDLE and re-arms prebuffer. */
        const val DEFAULT_IDLE_TIMEOUT_MILLIS = 200

        /** Initial ring capacity (grows as needed for large synthesis chunks). */
        const val DEFAULT_INITIAL_CAPACITY_MILLIS = 250

        private fun evenBytes(sampleRate: Int, millis: Int): Int {
            val raw = (sampleRate.toLong() * BYTES_PER_SAMPLE * millis) / 1000L
            val even = raw.toInt() and 1.inv()
            require(even >= 2) { "frame window too small: ${millis}ms at ${sampleRate}Hz" }
            return even
        }
    }
}
