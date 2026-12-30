package com.vocahq.vocaphone.dictation

import com.vocahq.vocaphone.audio.MicrophoneInterruptedException
import com.vocahq.vocaphone.audio.MicrophoneInterruption
import com.vocahq.vocaphone.gateway.GatewayException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class CaptureFailureCodeTest {
    private fun interrupted(by: MicrophoneInterruption) = MicrophoneInterruptedException(by, "")

    @Test
    fun `a silenced microphone is in use, whenever it is found out`() {
        val silenced = interrupted(MicrophoneInterruption.SILENCED)
        assertTrue(lostToAnotherApp(silenced))
        assertEquals("microphone_silenced", captureFailureCode(silenced, otherwise = "microphone_unavailable"))
        assertEquals("microphone_silenced", captureFailureCode(silenced, otherwise = "audio_interrupted"))
    }

    @Test
    fun `other failures keep the code for how far the start got`() {
        for (error in listOf(
            null,
            IllegalStateException(),
            interrupted(MicrophoneInterruption.FOCUS_LOST),
            interrupted(MicrophoneInterruption.CAPTURE_LOST),
        )) {
            assertFalse(lostToAnotherApp(error))
            for (code in listOf("audio_interrupted", "microphone_unavailable")) {
                assertEquals(code, captureFailureCode(error, otherwise = code))
            }
        }
    }

    @Test
    fun `an empty room is not speech, and a soft voice is`() {
        fun tone(amplitude: Int) = ShortArray(1_600) { (if (it % 2 == 0) amplitude else -amplitude).toShort() }
        assertFalse(couldBeSpeech(tone(0)))
        assertFalse(couldBeSpeech(tone(40)))
        assertTrue(couldBeSpeech(tone(150)))
    }

    @Test
    fun `a start is transcribed only when it could hold a word`() {
        assertFalse(worthTranscribing(0))
        assertFalse(worthTranscribing(4_799))
        assertTrue(worthTranscribing(4_800))
    }

    @Test
    fun `a microphone taken before any words says so, not that nothing was heard`() {
        val taken = MicrophoneInterruptedException(MicrophoneInterruption.SILENCED, "Another app")
        val explained = explainedBy(taken, GatewayException.emptyTranscript())
        assertEquals("microphone_silenced", explained.code)
        assertEquals("Another app", explained.userMessage)
        assertFalse(explained.retainsAudio)
    }

    @Test
    fun `so does one transcribed on the phone, and its recording is kept`() {
        val taken = MicrophoneInterruptedException(MicrophoneInterruption.SILENCED, "Another app")
        val wrapped = GatewayException(
            "local_transcription_failed", "", recoverable = true, cause = GatewayException.emptyTranscript(),
        )
        val explained = explainedBy(taken, wrapped)
        assertEquals("microphone_silenced", explained.code)
        assertTrue(explained.retainsAudio)
        val broken = GatewayException(
            "local_transcription_failed", "", recoverable = true, cause = IllegalStateException(),
        )
        assertSame(broken, explainedBy(taken, broken))
    }

    @Test
    fun `any other failure is left as it is`() {
        val taken = interrupted(MicrophoneInterruption.SILENCED)
        val unreachable = GatewayException("unreachable", "", recoverable = true)
        assertSame(unreachable, explainedBy(taken, unreachable))
        val empty = GatewayException.emptyTranscript()
        assertSame(empty, explainedBy(null, empty))
    }
}
