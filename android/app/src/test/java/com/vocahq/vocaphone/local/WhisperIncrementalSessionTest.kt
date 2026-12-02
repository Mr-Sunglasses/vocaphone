package com.vocahq.vocaphone.local

import com.vocahq.vocaphone.core.HallucinationGuard
import com.vocahq.vocaphone.local.SpeechActivityTest.Companion.RATE
import com.vocahq.vocaphone.local.SpeechActivityTest.Companion.room
import com.vocahq.vocaphone.local.SpeechActivityTest.Companion.tone
import java.util.Collections
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.roundToInt
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The chunking and merging of a Whisper dictation decoded at its pauses, on synthetic audio. */
class WhisperIncrementalSessionTest {

    /** Records every decode's length and answers with it, in tenths of a second. */
    private class Decoder(private val answer: (Int) -> String = { "chunk$it" }) {
        val sizes: MutableList<Int> = Collections.synchronizedList(mutableListOf())
        val finished = AtomicInteger()

        suspend fun decode(samples: FloatArray): LocalTranscription {
            sizes += samples.size
            val tenths = (samples.size * 10.0 / RATE).roundToInt()
            return LocalTranscription(answer(tenths), language = "en").also { finished.incrementAndGet() }
        }
    }

    private fun frames(samples: FloatArray): List<ShortArray> =
        samples.toList().chunked(RATE / 10).map { chunk ->
            ShortArray(chunk.size) { (chunk[it] * 32_767f).toInt().toShort() }
        }

    private fun <T> withSession(
        detector: SpeechActivityDetector? = LoudnessSpeechDetector(),
        commitSeconds: Int = WhisperIncrementalSession.COMMIT_SECONDS,
        decode: suspend (FloatArray) -> LocalTranscription,
        body: suspend (WhisperIncrementalSession) -> T,
    ): T = runBlocking {
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        try {
            val session = WhisperIncrementalSession(
                scope = scope,
                prepare = {},
                detector = { detector },
                decode = decode,
                commitSamples = commitSeconds * RATE,
            )
            withTimeout(10_000) { body(session) }
        } finally {
            scope.cancel()
        }
    }

    private suspend fun WhisperIncrementalSession.offerAll(samples: FloatArray) {
        frames(samples).forEach { assertTrue(offer(it)) }
    }

    private suspend fun waitFor(condition: () -> Boolean) {
        while (!condition()) delay(5)
    }

    @Test
    fun `a dictation ending in a pause is decoded before Stop and the answer reused`() {
        val decoder = Decoder()
        val result = withSession(decode = decoder::decode) { session ->
            session.offerAll(tone(4.0) + room(2.0))
            session.finish()
        }
        val end = 4 * RATE + SpeechActivity.TAIL_PADDING_SAMPLES
        assertEquals(listOf(end), decoder.sizes)
        assertTrue(result.reusedEarlyDecode)
        assertTrue(result.isSafe)
        assertEquals("chunk44", result.transcription.text)
        assertEquals(1_600, result.trimmedMillis)
        assertEquals(HallucinationGuard.Speech.CONFIRMED, result.speech)
    }

    @Test
    fun `speech after the pause is decoded at Stop`() {
        val decoder = Decoder()
        val result = withSession(decode = decoder::decode) { session ->
            session.offerAll(tone(3.0) + room(1.0))
            waitFor { decoder.finished.get() == 1 }
            session.offerAll(tone(2.0) + room(0.05))
            session.finish()
        }
        assertEquals(listOf(34 * RATE / 10, 6 * RATE + RATE / 20), decoder.sizes)
        assertFalse(result.reusedEarlyDecode)
        // Only the decode of the whole recording is the transcript: the early
        // one was of a recording that had not ended yet.
        assertEquals("chunk61", result.transcription.text)
    }

    @Test
    fun `a long dictation is committed in chunks at its pauses, so Stop decodes nothing`() {
        val decoder = Decoder()
        val phrase = tone(2.5) + room(1.0)
        val result = withSession(commitSeconds = 3, decode = decoder::decode) { session ->
            session.offerAll(phrase)
            waitFor { decoder.finished.get() == 1 }
            session.offerAll(phrase)
            waitFor { decoder.finished.get() == 2 }
            session.offerAll(phrase)
            waitFor { decoder.finished.get() == 3 }
            session.offerAll(phrase)
            session.finish()
        }
        // The early decode of the first phrase, then three chunks, each ending
        // just past its last word; the room tone left at Stop is the pause
        // after the last of them, and is never decoded.
        assertEquals(listOf(29, 64, 35, 35), decoder.sizes.map { it * 10 / RATE })
        assertEquals("chunk64 chunk35 chunk35", result.transcription.text)
        assertTrue(result.isSafe)
        assertEquals(600, result.trimmedMillis)
    }

    @Test
    fun `chunks in a language written without spaces are joined without one`() {
        val answers = ArrayDeque(listOf("你好", "今天", "天气很好"))
        val decoder = Decoder { answers.removeFirst() }
        val phrase = tone(2.5) + room(1.0)
        val result = withSession(commitSeconds = 3, decode = decoder::decode) { session ->
            session.offerAll(phrase)
            waitFor { decoder.finished.get() == 1 }
            session.offerAll(phrase)
            waitFor { decoder.finished.get() == 2 }
            session.offerAll(tone(2.5) + room(0.05))
            session.finish()
        }
        assertEquals("今天天气很好", result.transcription.text)
    }

    @Test
    fun `without a detector the whole recording is decoded at Stop`() {
        val decoder = Decoder()
        val samples = tone(4.0) + room(2.0)
        val result = withSession(detector = null, decode = decoder::decode) { session ->
            session.offerAll(samples)
            session.finish()
        }
        assertEquals(listOf(samples.size), decoder.sizes)
        assertEquals(HallucinationGuard.Speech.UNCHECKED, result.speech)
        assertEquals(0, result.trimmedMillis)
    }

    @Test
    fun `a silent room is positive evidence of no speech, and is not trimmed`() {
        val decoder = Decoder { "Thank you." }
        val samples = room(2.0)
        val result = withSession(decode = decoder::decode) { session ->
            session.offerAll(samples)
            session.finish()
        }
        assertEquals(listOf(samples.size), decoder.sizes)
        assertEquals(HallucinationGuard.Speech.UNCONFIRMED, result.speech)
        assertEquals("", HallucinationGuard.filter(result.transcription.text, result.speech, "en"))
    }

    @Test
    fun `a whispered reply the detector missed is still speech`() {
        val result = withSession(decode = Decoder()::decode) { session ->
            session.offerAll(room(1.0) + tone(0.3, amplitude = 0.004f) + room(1.0))
            session.finish()
        }
        assertEquals(HallucinationGuard.Speech.CONFIRMED, result.speech)
    }

    @Test
    fun `a short reply said over the start cue is never called silence`() {
        // "Bye" under the tone, too short for the detector, then a quiet room.
        val result = withSession(decode = Decoder { "Bye." }::decode) { session ->
            frames(tone(0.2, amplitude = 0.02f) + room(0.1)).forEach { assertTrue(session.offer(it, underCue = true)) }
            session.offerAll(room(1.5))
            session.finish()
        }
        assertEquals(HallucinationGuard.Speech.CONFIRMED, result.speech)
        assertEquals("Bye.", HallucinationGuard.filter(result.transcription.text, result.speech, "en"))
    }

    @Test
    fun `the start cue is heard as silence by the detector`() {
        val detector = LoudnessSpeechDetector()
        withSession(detector = detector, decode = Decoder()::decode) { session ->
            frames(tone(0.3)).forEach { assertTrue(session.offer(it, underCue = true)) }
            session.offerAll(room(1.5))
            session.finish()
        }
        assertTrue(detector.heard.take(3).all { frame -> frame.all { it == 0f } })
        assertTrue(detector.closed)
    }

    @Test
    fun `a chunk that fails to decode sends the caller to the recording`() {
        val calls = AtomicInteger()
        val result = withSession(commitSeconds = 3, decode = { samples ->
            if (calls.incrementAndGet() == 2) error("native decode failed")
            LocalTranscription("words ${samples.size}")
        }) { session ->
            val phrase = tone(2.5) + room(1.0)
            session.offerAll(phrase)
            waitFor { calls.get() == 1 }
            session.offerAll(phrase)
            waitFor { calls.get() == 2 }
            // The session stops taking frames once a chunk is lost.
            frames(phrase).forEach { session.offer(it) }
            session.finish()
        }
        assertNotNull(result.processingError)
        assertFalse(result.isSafe)
    }

    @Test
    fun `a chunk that decodes to nothing is a loss`() {
        val answers = ArrayDeque(listOf("early", "", "late"))
        val decoder = Decoder { answers.removeFirst() }
        val phrase = tone(2.5) + room(1.0)
        val result = withSession(commitSeconds = 3, decode = decoder::decode) { session ->
            session.offerAll(phrase)
            waitFor { decoder.finished.get() == 1 }
            session.offerAll(phrase)
            waitFor { decoder.finished.get() == 2 }
            session.offerAll(tone(2.5) + room(0.05))
            session.finish()
        }
        assertTrue(result.droppedAudibleChunk)
        assertFalse(result.isSafe)
    }

    @Test
    fun `an early decode overtaken by speech is stopped rather than waited for`() {
        val calls = AtomicInteger()
        val result = withSession(decode = { samples ->
            // Stands in for a decode far slower than the rest of the capture.
            if (calls.incrementAndGet() == 1) delay(60_000)
            LocalTranscription("final ${samples.size}")
        }) { session ->
            session.offerAll(tone(3.0) + room(1.0))
            waitFor { calls.get() == 1 }
            session.offerAll(tone(3.0))
            session.finish()
        }
        assertEquals("final ${7 * RATE}", result.transcription.text)
    }

    @Test
    fun `a dictation cancelled while waiting at Stop stops the decode it was waiting for`() = runBlocking {
        // The session lives in a scope that outlives the dictation, as the
        // controller's does; only the wait in finish() belongs to the dictation.
        val sessionScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        val started = CompletableDeferred<Unit>()
        val decodeCancelled = CompletableDeferred<Unit>()
        try {
            val session = WhisperIncrementalSession(
                scope = sessionScope,
                prepare = {},
                detector = { null },
                decode = {
                    started.complete(Unit)
                    try {
                        delay(60_000)
                        LocalTranscription("never")
                    } catch (error: CancellationException) {
                        decodeCancelled.complete(Unit)
                        throw error
                    }
                },
            )
            session.offerAll(tone(1.0))
            val dictation = launch(Dispatchers.Default) { session.finish() }
            withTimeout(5_000) { started.await() }
            dictation.cancel()
            withTimeout(5_000) { decodeCancelled.await() }
        } finally {
            sessionScope.cancel()
        }
    }

    @Test
    fun `a quieter passage in a later chunk is levelled with the gain so far`() {
        val peaks = Collections.synchronizedList(mutableListOf<Float>())
        val result = withSession(commitSeconds = 3, decode = { samples ->
            peaks += samples.maxOf { kotlin.math.abs(it) }
            LocalTranscription("words")
        }) { session ->
            session.offerAll(tone(2.5, amplitude = 0.1f) + room(1.0))
            waitFor { peaks.size == 1 }
            session.offerAll(tone(2.5, amplitude = 0.1f) + room(1.0))
            waitFor { peaks.size == 2 }
            session.offerAll(tone(2.5, amplitude = 0.1f) + room(0.05))
            session.finish()
        }
        // Every chunk reaches the model at the level the first one did.
        assertTrue(peaks.toString(), peaks.all { it > 0.5f })
        assertFalse(result.conditioningChanged)
    }
}
