package com.vocahq.vocaphone.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * #403: a screen that sleeps mid-dictation locks the phone and the field goes
 * with it, so the screen stays on for the whole busy stretch.
 */
class ScreenWakeTest {

    @Test
    fun theWholeBusyStretchKeepsTheScreenOn() {
        for (phase in DictationPhase.entries) {
            assertEquals(phase.name, phase.isBusy, phase.keepsScreenOn)
        }
        assertTrue(DictationPhase.LISTENING.keepsScreenOn)
        assertTrue(DictationPhase.TRANSCRIBING.keepsScreenOn)
        assertFalse(DictationPhase.IDLE.keepsScreenOn)
        assertFalse(DictationPhase.READY_TO_INSERT.keepsScreenOn)
    }
}
