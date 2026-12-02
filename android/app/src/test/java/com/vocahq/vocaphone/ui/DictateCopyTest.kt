package com.vocahq.vocaphone.ui

import com.vocahq.vocaphone.core.DictationPhase
import com.vocahq.vocaphone.settings.VocaPhoneSettings
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class DictateCopyTest {

    @Test
    fun idleDoesNotRepeatTapToDictate() {
        assertFalse(showDictateStatus(DictationPhase.IDLE))
        assertTrue(showDictateStatus(DictationPhase.LISTENING))
        assertTrue(showDictateStatus(DictationPhase.TRANSCRIBING))
        assertFalse(showDictateStatus(DictationPhase.FAILED))
    }

    @Test
    fun modelChipNamesTheOnDeviceModelOrGateway() {
        assertEquals(
            DictateCopy.NO_MODEL,
            dictateModelChipLabel(VocaPhoneSettings(localTranscriptionEnabled = true)),
        )
        assertEquals(
            DictateCopy.GATEWAY,
            dictateModelChipLabel(VocaPhoneSettings(localTranscriptionEnabled = false)),
        )
        assertEquals(
            "Parakeet TDT-CTC 110M English",
            dictateModelChipLabel(
                VocaPhoneSettings(
                    localTranscriptionEnabled = true,
                    localModelId = "parakeet-tdt-ctc-110m-en",
                ),
            ),
        )
        assertEquals("Parakeet TDT-CTC 110M", compactModelChipLabel("Parakeet TDT-CTC 110M English"))
        assertEquals("Parakeet TDT 0.6B", compactModelChipLabel("Parakeet TDT 0.6B"))
    }

    @Test
    fun actionLabelsStayShort() {
        assertEquals("Dictate", DictateCopy.DICTATE)
        assertEquals("Clear", DictateCopy.CLEAR)
        assertFalse(DictateCopy.DICTATE.contains("Tap"))
        assertFalse(DictateCopy.DICTATE.contains("Start dictation"))
    }

    @Test
    fun scratchpadHintLeavesOnceThereIsTextOrARecording() {
        assertEquals("Tap Dictate and start talking.", DictateCopy.HINT)
        // Gateway users upload audio, so the hint must not promise otherwise.
        assertFalse(DictateCopy.HINT.contains("uploaded"))
        assertTrue(showScratchpadHint("", DictationPhase.IDLE))
        assertFalse(showScratchpadHint("hello", DictationPhase.IDLE))
        assertFalse(showScratchpadHint("", DictationPhase.LISTENING))
        assertFalse(showScratchpadHint("", DictationPhase.TRANSCRIBING))
        assertTrue(showScratchpadHint("", DictationPhase.FAILED))
    }

    @Test
    fun theModelChipSaysDownloadingWhileOneIsOnItsWay() {
        val local = VocaPhoneSettings(localTranscriptionEnabled = true)
        assertEquals(DictateCopy.DOWNLOADING, dictateModelChipLabel(local, downloading = "parakeet-unified-0.6b-en"))
        assertEquals(DictateCopy.NO_MODEL, dictateModelChipLabel(local, downloading = null))
    }
}
