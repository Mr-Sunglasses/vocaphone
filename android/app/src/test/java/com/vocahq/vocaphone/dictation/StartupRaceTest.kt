package com.vocahq.vocaphone.dictation

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * #169: a second tap on the mic while the first was still opening it reset
 * the state, retiring the generation the new dictation owned. Nothing could
 * end that dictation afterwards, and the screen stayed on "Transcribing".
 */
class StartupRaceTest {

    @Test
    fun aResultCannotBeDismissedWhileADictationIsStarting() {
        // The keyboard still shows the last "Inserted" (not busy), but a
        // recording pipeline has been launched and owns the next generation.
        assertFalse(transientClearable(phaseBusy = false, pipelineActive = true, repairSettled = false))
    }

    @Test
    fun aResultIsDismissedOnceNothingIsRunning() {
        assertTrue(transientClearable(phaseBusy = false, pipelineActive = false, repairSettled = false))
    }

    @Test
    fun aRepairFollowingADownloadCanStillBeDismissed() {
        assertTrue(transientClearable(phaseBusy = false, pipelineActive = true, repairSettled = true))
    }

    @Test
    fun aBusyDictationIsNeverDismissed() {
        assertFalse(transientClearable(phaseBusy = true, pipelineActive = true, repairSettled = false))
        assertFalse(transientClearable(phaseBusy = true, pipelineActive = false, repairSettled = false))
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
