package com.vocahq.vocaphone.local

import com.vocahq.vocaphone.core.HallucinationGuard
import java.io.File
import java.security.MessageDigest
import kotlin.math.sin
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Mirrors iOS's `SpeechActivityTests` for the shared rules. */
class SpeechActivityTest {

    @Test
    fun `the tail after the last word is cut with room to spare`() {
        val recording = tone(3.0) + room(2.0)
        val end = SpeechActivity.trimmedEnd(recording, listOf(SpeechRegion(0, 3 * RATE)))
        assertEquals(3 * RATE + SpeechActivity.TAIL_PADDING_SAMPLES, end)
    }

    @Test
    fun `no speech heard means nothing is cut`() {
        assertNull(SpeechActivity.trimmedEnd(tone(3.0) + room(2.0), emptyList()))
    }

    @Test
    fun `a last word the detector missed is kept`() {
        val recording = tone(3.0) + room(1.0) + tone(0.3, amplitude = 0.2f) + room(0.5)
        assertNull(SpeechActivity.trimmedEnd(recording, listOf(SpeechRegion(0, 3 * RATE))))
    }

    @Test
    fun `a quiet final word the detector missed is kept`() {
        // Against the speech it is nothing; against the room it is plainly a word.
        val recording = tone(3.0) + room(1.0) + tone(0.4, amplitude = 0.012f) + room(0.6)
        assertNull(SpeechActivity.trimmedEnd(recording, listOf(SpeechRegion(0, 3 * RATE))))
    }

    @Test
    fun `a tap at the end still trims`() {
        val recording = tone(3.0) + room(1.5)
        for (index in recording.size - 800 until recording.size) recording[index] += 0.6f
        assertEquals(
            3 * RATE + SpeechActivity.TAIL_PADDING_SAMPLES,
            SpeechActivity.trimmedEnd(recording, listOf(SpeechRegion(0, 3 * RATE))),
        )
    }

    @Test
    fun `a tail too short to matter is left alone`() {
        assertNull(SpeechActivity.trimmedEnd(tone(3.0) + room(0.45), listOf(SpeechRegion(0, 3 * RATE))))
    }

    @Test
    fun `a remainder that is only the pause after earlier speech is cut whole`() {
        assertEquals(0, SpeechActivity.trimmedEnd(room(3.0), emptyList(), speechBefore = true))
    }

    @Test
    fun `a remainder holding a word the detector missed is kept`() {
        val remainder = room(1.0) + tone(0.4, amplitude = 0.012f) + room(1.0)
        assertNull(SpeechActivity.trimmedEnd(remainder, emptyList(), speechBefore = true))
    }

    @Test
    fun `regions are moved into a buffer that starts later`() {
        val moved = SpeechActivity.regions(listOf(SpeechRegion(0, 100), SpeechRegion(150, 400)), from = 200)
        assertEquals(listOf(SpeechRegion(0, 200)), moved)
    }

    @Test
    fun `a silent room is near silence`() {
        assertTrue(SpeechActivity.isNearSilence(room(2.0)))
    }

    @Test
    fun `a whispered reply is not near silence`() {
        assertFalse(SpeechActivity.isNearSilence(room(1.0) + tone(0.3, amplitude = 0.004f) + room(1.0)))
        assertFalse(SpeechActivity.isNearSilence(room(1.0) + tone(0.3, amplitude = 0.0025f) + room(1.0)))
    }

    @Test
    fun `under a second proves nothing`() {
        assertFalse(SpeechActivity.isNearSilence(room(0.9)))
    }

    @Test
    fun `frame levels measured in pieces judge as the whole recording does`() {
        for (recording in listOf(room(2.0), room(1.0) + tone(0.3, amplitude = 0.004f) + room(1.0), tone(2.0))) {
            val levels = SpeechActivity.FrameLevels()
            recording.toList().chunked(1_234).forEach { levels.append(it.toFloatArray()) }
            assertEquals(SpeechActivity.isNearSilence(recording), SpeechActivity.isNearSilenceLevels(levels.toFloatArray()))
        }
    }

    @Test
    fun `the guard is only told about silence when a detector listened`() {
        assertEquals(HallucinationGuard.Speech.UNCHECKED, HallucinationGuard.Speech.of(false, false))
        assertEquals(HallucinationGuard.Speech.UNCHECKED, HallucinationGuard.Speech.of(false, true))
        assertEquals(HallucinationGuard.Speech.CONFIRMED, HallucinationGuard.Speech.of(true, true))
        assertEquals(HallucinationGuard.Speech.UNCONFIRMED, HallucinationGuard.Speech.of(true, false))
    }

    /** The bundled model is the pinned sherpa-onnx release asset, byte for byte. */
    @Test
    fun `the bundled Silero model matches its pin`() {
        val model = generateSequence(File("").absoluteFile) { it.parentFile }
            .map { File(it, "assets/vad/${SileroSpeechDetector.ASSET}") }
            .first { it.isFile }
        assertEquals(SileroSpeechDetector.SIZE_BYTES, model.length())
        val digest = MessageDigest.getInstance("SHA-256").digest(model.readBytes())
            .joinToString("") { "%02x".format(it) }
        assertEquals(SileroSpeechDetector.SHA256, digest)
    }

    companion object {
        const val RATE = SpeechActivity.SAMPLE_RATE

        fun tone(seconds: Double, amplitude: Float = 0.4f): FloatArray =
            FloatArray((RATE * seconds).toInt()) { amplitude * sin(it * 0.08f) }

        fun room(seconds: Double, level: Float = 0.0005f): FloatArray =
            FloatArray((RATE * seconds).toInt()) { if (it % 2 == 0) level else -level }
    }
}
