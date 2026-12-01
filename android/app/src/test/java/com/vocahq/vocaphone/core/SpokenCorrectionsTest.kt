package com.vocahq.vocaphone.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** `assets/dictation/spoken_corrections.json`, which `SpokenCorrectionsTests.swift` reads too. */
class SpokenCorrectionsTest {

    @Test
    fun stage() {
        val cases = FinishingFixtures.cases("spoken_corrections.json", "resolve")
        assertTrue(cases.size > 30)
        for (case in cases) {
            val text = case.getString("text")
            assertEquals(text, case.getString("expected"), SpokenCorrections.resolve(text))
        }
    }

    @Test
    fun funnel() {
        val cases = FinishingFixtures.cases("spoken_corrections.json", "funnel")
        assertTrue(cases.isNotEmpty())
        for (case in cases) {
            val text = case.getString("text")
            val finished = DictatedTranscript.finished(
                text,
                style = WritingStyle.entries.first { it.wireValue == case.optString("style", "formal") },
                language = case.optString("language", "en"),
                repairSpeech = true,
            )
            assertEquals(text, case.getString("expected"), finished)
        }
    }

    /** Clean up speech off keeps every word the model heard. */
    @Test
    fun `only with clean up speech`() {
        assertEquals(
            "The launch is in March, I mean April.",
            DictatedTranscript.finished(
                "the launch is in March, I mean April",
                style = WritingStyle.FORMAL,
                language = "en",
                repairSpeech = false,
            ),
        )
    }
}
