package com.vocahq.vocaphone.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** `assets/dictation/hallucinations.json`, which `HallucinationGuardTests.swift` reads too. */
class HallucinationGuardTest {

    @Test
    fun fixtures() {
        val cases = FinishingFixtures.cases("hallucinations.json", "filter")
        assertTrue(cases.size > 20)
        for (case in cases) {
            val text = case.getString("text")
            val speech = HallucinationGuard.Speech.valueOf(case.getString("speech").uppercase())
            val language = case.optString("language", "auto")
            assertEquals(
                "$text · $speech · $language",
                case.getString("expected"),
                HallucinationGuard.filter(text, speech, language),
            )
        }
    }

    @Test
    fun keys() {
        val cases = FinishingFixtures.cases("hallucinations.json", "keys")
        assertTrue(cases.isNotEmpty())
        for (case in cases) assertEquals(case.getString("expected"), HallucinationGuard.key(case.getString("text")))
    }

    /**
     * A stock phrase over a recording that held no speech never reaches the
     * field, whatever the style; one over a recording that did always does.
     */
    @Test
    fun `the funnel drops a stock phrase only when the recording held no speech`() {
        fun finished(speech: HallucinationGuard.Speech, style: WritingStyle = WritingStyle.FORMAL) =
            DictatedTranscript.finished("Thank you.", style = style, speech = speech, repairSpeech = true)
        assertEquals("", finished(HallucinationGuard.Speech.UNCONFIRMED))
        assertEquals("", finished(HallucinationGuard.Speech.UNCONFIRMED, WritingStyle.RAW))
        assertEquals("Thank you.", finished(HallucinationGuard.Speech.CONFIRMED))
        assertEquals("Thank you.", finished(HallucinationGuard.Speech.UNCHECKED))
    }
}
