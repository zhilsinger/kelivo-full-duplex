package com.ashrafksalim.flutter_auto_echo_cancellation_websocket

import com.ashrafksalim.flutter_auto_echo_cancellation_websocket.PlaybackBuffer.ReadStatus
import java.io.ByteArrayOutputStream
import java.util.concurrent.atomic.AtomicReference
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PlaybackBufferTest {

    // 8 kHz mono PCM16, 10 ms frames = 160 bytes; 40 ms prebuffer = 640 bytes.
    private fun testBuffer(
        prebufferMillis: Int = 40,
        prebufferTimeoutMillis: Int = 25,
        idleTimeoutMillis: Int = 60,
        initialCapacityMillis: Int = 100,
    ) = PlaybackBuffer(
        sampleRate = 8000,
        frameMillis = 10,
        prebufferMillis = prebufferMillis,
        prebufferTimeoutMillis = prebufferTimeoutMillis,
        idleTimeoutMillis = idleTimeoutMillis,
        initialCapacityMillis = initialCapacityMillis,
    )

    private class AsyncReader(buffer: PlaybackBuffer, epoch: Long) {
        private val out = ByteArray(buffer.frameBytes)
        private val result = AtomicReference<PlaybackBuffer.ReadResult?>()
        private val thread = Thread {
            result.set(buffer.readFrame(out, epoch))
        }.apply {
            isDaemon = true
            start()
        }

        fun poll(): PlaybackBuffer.ReadResult? = result.get()

        fun await(timeoutMs: Long = 1500): PlaybackBuffer.ReadResult {
            thread.join(timeoutMs)
            return result.get() ?: throw AssertionError("readFrame did not return within ${timeoutMs}ms")
        }

        fun bytes(): ByteArray {
            val r = result.get() ?: return ByteArray(0)
            return out.copyOf(r.bytes)
        }
    }

    private fun readOnce(buffer: PlaybackBuffer, epoch: Long): Pair<PlaybackBuffer.ReadResult, ByteArray> {
        val out = ByteArray(buffer.frameBytes)
        val result = buffer.readFrame(out, epoch)
        return result to out.copyOf(result.bytes)
    }

    @Test
    fun frameAndPrebufferGeometry() {
        val buffer = testBuffer()
        assertEquals(160, buffer.frameBytes) // 10 ms at 8 kHz mono PCM16
        assertEquals(640, buffer.prebufferBytes) // 40 ms
        val defaults = PlaybackBuffer()
        assertEquals(16000, defaults.sampleRate)
        assertEquals(640, defaults.frameBytes) // 20 ms at 16 kHz (AudioEngine rate)
        assertEquals(3840, defaults.prebufferBytes) // 120 ms
        assertEquals(20, defaults.frameMillis)
        assertEquals(120, defaults.prebufferMillis)
    }

    @Test
    fun prebufferWaitsUntilThresholdIsReached() {
        // Large timeout so only reaching the prebuffer threshold can release the reader.
        val buffer = testBuffer(prebufferMillis = 40, prebufferTimeoutMillis = 2000)
        buffer.enqueue(ByteArray(320) { 1 })
        val reader = AsyncReader(buffer, 0)
        Thread.sleep(40)
        assertNull("reader must wait for the 640-byte prebuffer", reader.poll())

        buffer.enqueue(ByteArray(320) { 2 })
        val result = reader.await()
        assertEquals(ReadStatus.FRAME, result.status)
        assertEquals(160, result.bytes)
        assertArrayEquals(ByteArray(160) { 1 }, reader.bytes())
        assertEquals(480, buffer.bufferedBytes())
    }

    @Test
    fun prebufferThresholdReleasesWithoutWaitingForTimeout() {
        val buffer = testBuffer(prebufferMillis = 40, prebufferTimeoutMillis = 2000)
        buffer.enqueue(ByteArray(640) { 7 })
        val started = System.nanoTime()
        val (result, data) = readOnce(buffer, 0)
        val elapsedMs = (System.nanoTime() - started) / 1_000_000L
        assertEquals(ReadStatus.FRAME, result.status)
        assertEquals(160, result.bytes)
        assertArrayEquals(ByteArray(160) { 7 }, data)
        assertTrue("threshold release took ${elapsedMs}ms", elapsedMs < 200)
    }

    @Test
    fun prebufferTimeoutReleasesSlowSynthesisWithoutStalling() {
        // 120 ms target, but only 20 ms of audio arrives; the 25 ms timeout must
        // release playback instead of waiting for more audio.
        val buffer = testBuffer(prebufferMillis = 120, prebufferTimeoutMillis = 25)
        buffer.enqueue(ByteArray(320) { 3 })
        val started = System.nanoTime()
        val (result, data) = readOnce(buffer, 0)
        val elapsedMs = (System.nanoTime() - started) / 1_000_000L
        assertEquals(ReadStatus.FRAME, result.status)
        assertEquals(160, result.bytes)
        assertArrayEquals(ByteArray(160) { 3 }, data)
        assertTrue("expected ~25 ms timeout wait, took ${elapsedMs}ms", elapsedMs in 15..1000)
    }

    @Test
    fun writesFixedFramesThenPartialTailThenIdle() {
        val buffer = testBuffer(prebufferMillis = 40, prebufferTimeoutMillis = 15, idleTimeoutMillis = 50)
        val data = ByteArray(1000) { (it % 251).toByte() }
        buffer.enqueue(data)
        val collected = ByteArrayOutputStream()
        var partialFrames = 0
        val epoch = buffer.currentEpoch()
        while (collected.size() < data.size) {
            val (result, bytes) = readOnce(buffer, epoch)
            assertEquals(ReadStatus.FRAME, result.status)
            assertTrue("frame bytes ${result.bytes}", result.bytes in 2..buffer.frameBytes)
            if (result.bytes != buffer.frameBytes) partialFrames++
            collected.write(bytes)
        }
        // 6 x 160-byte frames + one 40-byte partial tail.
        assertArrayEquals(data, collected.toByteArray())
        assertEquals(1, partialFrames)

        val started = System.nanoTime()
        val (idle, _) = readOnce(buffer, epoch)
        val elapsedMs = (System.nanoTime() - started) / 1_000_000L
        assertEquals(ReadStatus.IDLE, idle.status)
        assertTrue("expected ~50 ms idle wait, took ${elapsedMs}ms", elapsedMs in 20..1000)

        val stats = buffer.stats()
        assertEquals(1000L, stats.enqueuedBytes)
        assertEquals(1000L, stats.deliveredBytes)
        assertEquals(7L, stats.framesDelivered)
        assertEquals(1L, stats.underruns)
        assertEquals(1L, stats.idleEvents)
        assertFalse(stats.hasCarryByte)
    }

    @Test
    fun oddLengthChunksCarrySampleAlignment() {
        val buffer = testBuffer(prebufferMillis = 40, prebufferTimeoutMillis = 10)
        buffer.enqueue(byteArrayOf(1, 2, 3))
        var stats = buffer.stats()
        assertEquals(2, stats.bufferedBytes)
        assertTrue("trailing odd byte should be carried", stats.hasCarryByte)
        assertEquals(2L, stats.enqueuedBytes)

        buffer.enqueue(byteArrayOf(4, 5, 6, 7))
        stats = buffer.stats()
        assertEquals(6, stats.bufferedBytes)
        assertTrue(stats.hasCarryByte)
        assertEquals(6L, stats.enqueuedBytes)

        buffer.enqueue(byteArrayOf(8))
        stats = buffer.stats()
        assertEquals(8, stats.bufferedBytes)
        assertFalse(stats.hasCarryByte)
        assertEquals(8L, stats.enqueuedBytes)

        // Prebuffer (640 B) is never reached, so the timeout releases the 8-byte tail.
        val (result, bytes) = readOnce(buffer, 0)
        assertEquals(ReadStatus.FRAME, result.status)
        assertEquals(8, result.bytes)
        assertArrayEquals(byteArrayOf(1, 2, 3, 4, 5, 6, 7, 8), bytes)
    }

    @Test
    fun clearDiscardsQueuedAudioAndBumpsFlushEpoch() {
        val buffer = testBuffer()
        buffer.enqueue(ByteArray(640) { 0x11 })

        val (first, firstBytes) = readOnce(buffer, 0)
        assertEquals(ReadStatus.FRAME, first.status)
        assertArrayEquals(ByteArray(160) { 0x11 }, firstBytes)

        // A trailing odd byte queued before clear must be discarded too.
        buffer.enqueue(byteArrayOf(0x33))
        assertTrue(buffer.stats().hasCarryByte)
        buffer.clear()
        assertEquals(1L, buffer.currentEpoch())
        assertEquals(0, buffer.bufferedBytes())
        assertFalse(buffer.stats().hasCarryByte)

        // Old epoch sees FLUSHED immediately, without waiting or returning audio.
        val flushed = buffer.readFrame(ByteArray(160), 0)
        assertEquals(ReadStatus.FLUSHED, flushed.status)
        assertEquals(1L, flushed.flushEpoch)
        assertEquals(0, flushed.bytes)

        // New audio is delivered under the new epoch and not mixed with stale bytes.
        buffer.enqueue(ByteArray(640) { 0x22 })
        val stillOld = buffer.readFrame(ByteArray(160), 0)
        assertEquals(ReadStatus.FLUSHED, stillOld.status)
        val (fresh, freshBytes) = readOnce(buffer, 1)
        assertEquals(ReadStatus.FRAME, fresh.status)
        assertArrayEquals(ByteArray(160) { 0x22 }, freshBytes)
        assertEquals(480, buffer.bufferedBytes())
    }

    @Test
    fun clearWakesBlockedReader() {
        val buffer = testBuffer()
        val reader = AsyncReader(buffer, 0)
        Thread.sleep(25)
        assertNull(reader.poll())
        buffer.clear()
        val result = reader.await()
        assertEquals(ReadStatus.FLUSHED, result.status)
        assertEquals(1L, result.flushEpoch)
    }

    @Test
    fun closeWakesBlockedReader() {
        val buffer = testBuffer()
        val reader = AsyncReader(buffer, 0)
        Thread.sleep(25)
        assertNull(reader.poll())
        buffer.close()
        val result = reader.await()
        assertEquals(ReadStatus.CLOSED, result.status)
        assertTrue(buffer.isClosed())
        assertTrue(buffer.stats().closed)
    }

    @Test
    fun idleRearmsPrebufferForNextUtterance() {
        val buffer = testBuffer(prebufferMillis = 40, prebufferTimeoutMillis = 25, idleTimeoutMillis = 30)
        buffer.enqueue(ByteArray(640) { 5 })
        val epoch = buffer.currentEpoch()
        for (i in 0 until 4) {
            val (result, data) = readOnce(buffer, epoch)
            assertEquals(ReadStatus.FRAME, result.status)
            assertEquals(160, result.bytes)
            assertArrayEquals(ByteArray(160) { 5 }, data)
        }
        val (idle, _) = readOnce(buffer, epoch)
        assertEquals(ReadStatus.IDLE, idle.status)
        assertEquals(1L, buffer.stats().underruns)

        // Next utterance: 20 ms of audio is below the 40 ms prebuffer threshold,
        // so the re-armed prebuffer holds it for ~25 ms before releasing.
        buffer.enqueue(ByteArray(320) { 9 })
        val started = System.nanoTime()
        val (next, nextBytes) = readOnce(buffer, epoch)
        val elapsedMs = (System.nanoTime() - started) / 1_000_000L
        assertEquals(ReadStatus.FRAME, next.status)
        assertEquals(160, next.bytes)
        assertArrayEquals(ByteArray(160) { 9 }, nextBytes)
        assertTrue("re-armed prebuffer should wait ~25 ms, took ${elapsedMs}ms", elapsedMs in 10..1000)
    }

    @Test
    fun largeSynthesisChunkGrowsBufferAndPreservesEveryByte() {
        // Initial ring capacity is 100 ms = 1600 bytes; Phonon can deliver a
        // 1+ second chunk (~40 kB at 16 kHz) in one enqueue.
        val buffer = testBuffer(prebufferMillis = 40, prebufferTimeoutMillis = 15, idleTimeoutMillis = 30)
        val chunk = ByteArray(5000) { ((it * 7 + 3) % 256).toByte() }
        buffer.enqueue(chunk)
        val collected = ByteArrayOutputStream()
        val epoch = buffer.currentEpoch()
        while (collected.size() < chunk.size) {
            val (result, bytes) = readOnce(buffer, epoch)
            assertEquals(ReadStatus.FRAME, result.status)
            collected.write(bytes)
        }
        assertArrayEquals(chunk, collected.toByteArray())
        val stats = buffer.stats()
        assertEquals(5000L, stats.enqueuedBytes)
        assertEquals(5000L, stats.deliveredBytes)
        assertEquals(32L, stats.framesDelivered) // 31 x 160 + 40 tail
        assertEquals(0, stats.bufferedBytes)
    }

    @Test
    fun fasterThanRealtimeStreamingDoesNotUnderrun() {
        val buffer = testBuffer(prebufferMillis = 40, prebufferTimeoutMillis = 40, idleTimeoutMillis = 200)
        val frameCount = 25
        val frameBytes = buffer.frameBytes
        val writer = Thread {
            for (i in 0 until frameCount) {
                buffer.enqueue(ByteArray(frameBytes) { i.toByte() })
                if (i >= 3) Thread.sleep(2) // after the 4-frame prebuffer, 2 ms per 10 ms frame
            }
        }.apply {
            isDaemon = true
            start()
        }
        val collected = ByteArrayOutputStream()
        val epoch = buffer.currentEpoch()
        for (i in 0 until frameCount) {
            val (result, bytes) = readOnce(buffer, epoch)
            assertEquals("frame $i status", ReadStatus.FRAME, result.status)
            assertEquals(frameBytes, result.bytes)
            assertEquals("frame $i order", i.toByte(), bytes[0])
            collected.write(bytes)
            Thread.sleep(3) // playback consumes slower than the writer produces
        }
        writer.join(1000)
        assertEquals(frameCount * frameBytes, collected.size())
        assertEquals(0L, buffer.stats().underruns)
        assertEquals(0L, buffer.stats().idleEvents)
    }
}
