package com.vocahq.vocaphone.overlay

import com.vocahq.vocaphone.core.DictationPhase
import com.vocahq.vocaphone.core.DictationState
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** #476: a transcript the field did not take is offered for copying, on a tap. */
class BubbleCopyTest {

    @Test
    fun aTranscriptThatIsNotInTheFieldCanBeCopied() {
        val state = DictationState(phase = DictationPhase.READY_TO_INSERT, transcript = "See you at six.")
        assertTrue(bubbleOffersCopy(state))
        assertEquals("Not inserted. In History", bubbleStatus(state))
    }

    @Test
    fun nothingElseOffersCopy() {
        for (phase in DictationPhase.entries.filter { it != DictationPhase.READY_TO_INSERT }) {
            assertFalse(phase.name, bubbleOffersCopy(DictationState(phase = phase, transcript = "Hello.")))
        }
        assertFalse(bubbleOffersCopy(DictationState(phase = DictationPhase.READY_TO_INSERT, transcript = " ")))
        assertFalse(bubbleOffersCopy(DictationState(phase = DictationPhase.READY_TO_INSERT)))
    }

    @Test
    fun otherPhasesKeepTheirStatus() {
        val inserted = DictationState(phase = DictationPhase.INSERTED, transcript = "Hello.")
        assertEquals(inserted.statusText, bubbleStatus(inserted))
    }
}
