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

    /** Every stage reads the model's own letters, so English beside Serbian is finished as English. */
    @Test
    fun `English beside Serbian keeps its own rules`() {
        fun finished(text: String, style: WritingStyle = WritingStyle.FORMAL, snippets: List<Snippet> = emptyList()) =
            DictatedTranscript.finished(
                text, style = style, language = "en", repairSpeech = true, spokenPunctuation = true,
                serbianLatin = true, snippets = snippets,
            )
        assertEquals(
            "See you tomorrow, thanks. Sutra je sastanak.",
            finished("See you tomorrow comma thanks. Сутра је састанак."),
        )
        assertEquals(
            "Enter your PIN. Sutra je sastanak.",
            finished("Enter your PIN. Сутра је састанак.", snippets = listOf(Snippet("1", "пин", "1234"))),
        )
        assertEquals("Ja sam. Ja sam. Ja sam.", finished("Ја сам. Ja sam. Ја сам.", WritingStyle.RAW))
    }

    @Test
    fun `snippets saved in either alphabet expand, with digits on or off`() {
        for (trigger in listOf("мој потпис", "moj potpis")) {
            for (digits in listOf(true, false)) {
                assertEquals(
                    "Ovo je Ана.",
                    DictatedTranscript.finished(
                        "Ово је мој потпис.", style = WritingStyle.FORMAL, language = "sr", repairSpeech = true,
                        numbersAsDigits = digits, serbianLatin = true, snippets = listOf(Snippet("1", trigger, "Ана")),
                    ),
                )
            }
        }
    }

    /** The same with digits on or off, and whatever a replacement took out. */
    @Test
    fun `what the user saved does not change what is converted`() {
        for (digits in listOf(true, false)) {
            fun finished(text: String, snippets: List<Snippet>, replacements: List<WordReplacement> = emptyList()) =
                DictatedTranscript.finished(
                    text, style = WritingStyle.FORMAL, repairSpeech = true, numbersAsDigits = digits,
                    serbianLatin = true, snippets = snippets, replacements = replacements,
                )
            assertEquals(
                "Zovem se George.",
                finished("Зовем се Ђорђе.", emptyList(), listOf(WordReplacement(heard = "Ђорђе", written = "George"))),
            )
            assertEquals(
                "Ovo Ana.",
                finished("Ово је мој потпис.", listOf(Snippet("1", "је мој потпис", "Ana"), Snippet("2", "0", "nula"))),
            )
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
