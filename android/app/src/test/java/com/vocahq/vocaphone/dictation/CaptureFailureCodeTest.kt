package com.vocahq.vocaphone.dictation

import com.vocahq.vocaphone.audio.MicrophoneInterruptedException
import com.vocahq.vocaphone.audio.MicrophoneInterruption
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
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
    fun `a capture that was cut off was interrupted, even during the start`() {
        for (reason in listOf(MicrophoneInterruption.FOCUS_LOST, MicrophoneInterruption.CAPTURE_LOST)) {
            val error = interrupted(reason)
            assertFalse(lostToAnotherApp(error))
            assertEquals("audio_interrupted", captureFailureCode(error, otherwise = "microphone_unavailable"))
        }
    }

    @Test
    fun `other failures keep their own code`() {
        for (error in listOf(null, IllegalStateException())) {
            assertFalse(lostToAnotherApp(error))
            assertEquals("microphone_unavailable", captureFailureCode(error, otherwise = "microphone_unavailable"))
        }
    }
}
