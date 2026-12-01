package com.vocahq.vocaphone.core

import com.vocahq.vocaphone.settings.VocaPhoneSettings
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** `assets/dictation/numbers.json`, which `NumberWritingTests.swift` reads too. */
class NumberWritingTest {

    @Test
    fun `spoken numbers`() {
        val cases = FinishingFixtures.cases("numbers.json", "digits")
        assertTrue(cases.size > 10)
        for (case in cases) {
            val text = case.getString("text")
            assertEquals(text, case.getString("expected"), SpokenNumbers.digitsIn(text, smallNumbersAsWords = true))
        }
    }

    @Test
    fun figures() {
        val cases = FinishingFixtures.cases("numbers.json", "figures")
        assertTrue(cases.size > 10)
        for (case in cases) {
            val text = case.getString("text")
            assertEquals(text, case.getString("expected"), NumberWriting.wordsForFigures(text))
        }
        for (case in FinishingFixtures.cases("numbers.json", "figuresLowercase")) {
            val text = case.getString("text")
            assertEquals(text, case.getString("expected"), NumberWriting.wordsForFigures(text, false))
        }
    }

    @Test
    fun funnel() {
        val cases = FinishingFixtures.cases("numbers.json", "funnel")
        assertTrue(cases.isNotEmpty())
        for (case in cases) {
            val text = case.getString("text")
            val finished = DictatedTranscript.finished(
                text,
                style = WritingStyle.entries.first { it.wireValue == case.optString("style", "formal") },
                language = case.optString("language", "en"),
                repairSpeech = true,
                numbersAsDigits = true,
                smallNumbersAsWords = true,
                snippets = snippets(case),
                isDictionaryWord = { it in englishWords },
            )
            assertEquals(text, case.getString("expected"), finished)
        }
    }

    /** The keyboard's English word list, as the app loads it. */
    private val englishWords: Set<String> by lazy {
        java.io.File(FinishingFixtures.root.parentFile, "keyboard/en.txt").readLines()
            .map { it.trim().lowercase() }.filter { it.isNotEmpty() }.toHashSet()
    }

    private fun snippets(case: org.json.JSONObject): List<Snippet> {
        val items = case.optJSONArray("snippets") ?: return emptyList()
        return List(items.length()) { index ->
            val item = items.getJSONObject(index)
            Snippet("snippet-$index", item.getString("trigger"), item.getString("expansion"))
        }
    }

    /** Off, digits are what they were: every number a figure. */
    @Test
    fun `off by default`() {
        assertFalse(VocaPhoneSettings().smallNumbersAsWords)
        assertEquals("I have 2 ideas", SpokenNumbers.digitsIn("I have two ideas"))
        assertEquals(
            "We have 2 ideas.",
            DictatedTranscript.finished(
                "we have 2 ideas",
                style = WritingStyle.FORMAL,
                language = "en",
                repairSpeech = true,
                numbersAsDigits = true,
            ),
        )
    }
}
