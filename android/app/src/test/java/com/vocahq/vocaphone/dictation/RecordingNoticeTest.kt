package com.vocahq.vocaphone.dictation

import com.vocahq.vocaphone.core.DictationPhase
import com.vocahq.vocaphone.core.DictationState
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class RecordingNoticeTest {

    @Test
    fun whileTheMicrophoneIsOpenItSaysRecordingAndOffersFinish() {
        val notice = RecordingNotice.of(DictationState(phase = DictationPhase.LISTENING))
        assertEquals("Recording", notice.title)
        assertTrue(notice.offersFinish)
        assertEquals(
            "One minute left",
            RecordingNotice.of(DictationState(phase = DictationPhase.LISTENING, approachingLimit = true)).text,
        )
    }

    @Test
    fun afterItClosesThereIsNothingToFinish() {
        val notice = RecordingNotice.of(DictationState(phase = DictationPhase.TRANSCRIBING))
        assertEquals("Transcribing", notice.text)
        assertFalse(notice.offersFinish)
    }

    @Test
    fun theChronometerRunsFromCaptureStartOnlyWhileRecording() {
        val recording = DictationState(phase = DictationPhase.LISTENING, startedAtElapsedMillis = 5_000L)
        assertEquals(5_000L, RecordingNotice.of(recording).recordingSinceElapsedMillis)
        // The ticking duration is not part of the notice, so it is not re-posted every frame.
        assertEquals(RecordingNotice.of(recording), RecordingNotice.of(recording.copy(recordedMillis = 9_000L)))
        // The start time survives into later phases; the chronometer must not.
        assertNull(RecordingNotice.of(recording.copy(phase = DictationPhase.TRANSCRIBING)).recordingSinceElapsedMillis)
        // The placeholder notice posted before capture starts has no start yet.
        assertNull(RecordingNotice.of(DictationState(phase = DictationPhase.LISTENING)).recordingSinceElapsedMillis)
    }
}
