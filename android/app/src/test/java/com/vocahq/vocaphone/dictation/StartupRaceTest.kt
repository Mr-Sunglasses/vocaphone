package com.vocahq.vocaphone.dictation

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * #169: a second tap on the mic while the first was still opening it reset
 * the state, retiring the generation the new dictation owned. Nothing could
 * end that dictation afterwards, and the screen stayed on "Transcribing".
 */
class StartupRaceTest {

    @Test
    fun aResultDismissedWhileADictationIsStartingKeepsItsGeneration() {
        // The keyboard still shows the last "Inserted" (not busy), but a
        // recording pipeline has been launched and owns the next generation:
        // the screen clears, the generation stays.
        assertEquals(
            TransientClear.SCREEN_ONLY,
            transientClear(phaseBusy = false, pipelineActive = true, repairSettled = false),
        )
    }

    @Test
    fun aResultConsumedWhileItsPipelineSavesItIsStillCleared() {
        // The app reads READY_TO_INSERT while deliver() is writing History:
        // the dismissal must take effect, or the result is offered again.
        assertNotEquals(
            TransientClear.KEEP,
            transientClear(phaseBusy = false, pipelineActive = true, repairSettled = false),
        )
    }

    @Test
    fun aResultIsResetOnceNothingIsRunning() {
        assertEquals(
            TransientClear.RESET,
            transientClear(phaseBusy = false, pipelineActive = false, repairSettled = false),
        )
    }

    @Test
    fun aRepairFollowingADownloadIsReset() {
        assertEquals(
            TransientClear.RESET,
            transientClear(phaseBusy = false, pipelineActive = true, repairSettled = true),
        )
    }

    @Test
    fun aBusyDictationIsNeverDismissed() {
        assertEquals(TransientClear.KEEP, transientClear(phaseBusy = true, pipelineActive = true, repairSettled = false))
        assertEquals(TransientClear.KEEP, transientClear(phaseBusy = true, pipelineActive = false, repairSettled = false))
    }

    @Test
    fun aRepeatedStartWhileTheMicrophoneOpensIsTheSameRequest() {
        assertTrue(startStillPending(pipelineRecords = true, finishRequested = false, repairSettled = false))
    }

    @Test
    fun aStartAfterFinishOrCancelQueuesTheNextDictation() {
        // Finish and cancel both complete the finish signal: the pipeline is
        // unwinding, and a tap now is a new dictation to run after it.
        assertFalse(startStillPending(pipelineRecords = true, finishRequested = true, repairSettled = false))
    }

    @Test
    fun aStartBehindARepairOrARetryStillQueues() {
        assertFalse(startStillPending(pipelineRecords = true, finishRequested = false, repairSettled = true))
        assertFalse(startStillPending(pipelineRecords = false, finishRequested = false, repairSettled = false))
    }
}
