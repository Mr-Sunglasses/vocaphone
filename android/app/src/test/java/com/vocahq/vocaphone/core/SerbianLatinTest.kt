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

    /** "i" is "and", and "to", "sad" and "on" are English words too. */
    @Test
    fun `converted Serbian is never taken for English`() {
        val english = setOf("to", "i", "sad", "on", "je")
        for ((text, expected) in listOf(
            "То је то и то је то." to "To je to i to je to.",
            "Сад је и он." to "Sad je i on.",
        )) {
            for (upstream in listOf(true, false)) {
                assertEquals(
                    expected,
                    DictatedTranscript.finished(
                        text, style = WritingStyle.FORMAL, styledUpstream = upstream, repairSpeech = true,
                        serbianLatin = true, isDictionaryWord = { it.lowercase() in english },
                    ),
                )
            }
        }
    }

    @Test
    fun `snippets, words and replacements saved in Cyrillic still match`() {
        assertEquals(
            "Ovo je Ana, za Đorđe GitHub.",
            DictatedTranscript.finished(
                "Ово је мој потпис, за ђорђе гит хаб.", style = WritingStyle.FORMAL, repairSpeech = true,
                serbianLatin = true, snippets = listOf(Snippet("1", "мој потпис", "Ana")),
                vocabulary = listOf("Ђорђе"),
                replacements = listOf(WordReplacement(heard = "гит хаб", written = "GitHub")),
            ),
        )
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
