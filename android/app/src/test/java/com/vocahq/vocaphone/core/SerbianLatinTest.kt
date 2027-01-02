package com.vocahq.vocaphone.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** `assets/dictation/serbian_latin.json`, which `SerbianLatinTests.swift` reads too. */
class SerbianLatinTest {
    @Test
    fun fixtures() {
        val cases = FinishingFixtures.cases("serbian_latin.json", "convert")
        assertTrue(cases.size > 15)
        for (case in cases) {
            val text = case.getString("text")
            val language = case.optString("language", "auto")
            assertEquals("$text · $language", case.getString("expected"), SerbianLatin.apply(text, language))
        }
    }

    @Test
    fun `the funnel converts every style, and only when it is on`() {
        fun finished(on: Boolean, style: WritingStyle) = DictatedTranscript.finished(
            "Добар дан, Љиљо.", style = style, language = "sr", repairSpeech = true, serbianLatin = on,
        )
        for (style in listOf(WritingStyle.FORMAL, WritingStyle.RAW)) {
            assertEquals("Dobar dan, Ljiljo.", finished(on = true, style = style))
            assertEquals("Добар дан, Љиљо.", finished(on = false, style = style))
        }
    }

    /** The user's own words are spelled the way they write, so they meet the converted text. */
    @Test
    fun `custom words in Latin letters are found`() {
        assertEquals(
            "Zovem se Đorđe.",
            DictatedTranscript.finished(
                "Зовем се ђорђе.", style = WritingStyle.FORMAL, language = "sr", repairSpeech = true,
                serbianLatin = true, vocabulary = listOf("Đorđe"),
            ),
        )
    }
}
