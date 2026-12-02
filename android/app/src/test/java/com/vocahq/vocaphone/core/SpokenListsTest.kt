package com.vocahq.vocaphone.core

import com.vocahq.vocaphone.settings.VocaPhoneSettings
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** `assets/dictation/spoken_lists.json`, which `SpokenListsTests.swift` reads too. */
class SpokenListsTest {

    @Test
    fun stage() {
        val cases = FinishingFixtures.cases("spoken_lists.json", "apply")
        assertTrue(cases.size > 20)
        for (case in cases) {
            val text = case.getString("text")
            assertEquals(text, case.getString("expected"), SpokenLists.format(text))
        }
    }

    /** Ordinary speech that only looks like a list or a command. */
    @Test
    fun `leaves ordinary speech alone`() {
        val texts = FinishingFixtures.strings("spoken_lists.json", "unchanged")
        assertTrue(texts.size > 30)
        for (text in texts) assertEquals(text, text, SpokenLists.format(text))
    }

    @Test
    fun funnel() {
        val cases = FinishingFixtures.cases("spoken_lists.json", "funnel")
        assertTrue(cases.isNotEmpty())
        for (case in cases) {
            val text = case.getString("text")
            val finished = finished(
                text,
                case.optString("style", "formal"),
                case.optString("language", "en"),
                true,
                punctuation = case.optBoolean("spokenPunctuation", false),
            )
            assertEquals(text, case.getString("expected"), finished)
        }
    }

    @Test
    fun `funnel leaves ordinary speech as the setting off does`() {
        for (text in FinishingFixtures.strings("spoken_lists.json", "funnelUnchanged")) {
            assertEquals(text, finished(text, "formal", "en", false), finished(text, "formal", "en", true))
        }
    }

    @Test
    fun `off by default`() {
        assertFalse(VocaPhoneSettings().spokenLists)
        assertEquals(
            "First buy milk second call mom.",
            DictatedTranscript.finished("first buy milk second call mom", style = WritingStyle.FORMAL, language = "en", repairSpeech = true),
        )
    }

    /** A gateway has styled the text already; the list is still laid out. */
    @Test
    fun `gateway text`() {
        assertEquals(
            "1. Buy milk\n2. Call mom",
            DictatedTranscript.finished(
                "First, buy milk. Second, call mom.",
                style = WritingStyle.FORMAL,
                language = "en",
                styledUpstream = true,
                repairSpeech = true,
                spokenLists = true,
            ),
        )
    }

    /** With spoken punctuation, a dictated "new line" before the list keeps its break. */
    @Test
    fun `with spoken punctuation`() {
        assertEquals(
            "Groceries:\n1. Milk\n2. Eggs",
            DictatedTranscript.finished(
                "groceries colon first milk second eggs",
                style = WritingStyle.FORMAL,
                language = "en",
                repairSpeech = true,
                spokenPunctuation = true,
                spokenLists = true,
            ),
        )
    }

    /** Numbers in an item are written as digits; the markers are not read as figures. */
    @Test
    fun `with digits`() {
        assertEquals(
            "1. Buy 6 eggs\n2. Call at 5 pm",
            DictatedTranscript.finished(
                "first buy six eggs second call at five pm",
                style = WritingStyle.FORMAL,
                language = "en",
                repairSpeech = true,
                numbersAsDigits = true,
                spokenLists = true,
            ),
        )
    }

    private fun finished(text: String, style: String, language: String, lists: Boolean, punctuation: Boolean = false) =
        DictatedTranscript.finished(
            text,
            style = WritingStyle.entries.first { it.wireValue == style },
            language = language,
            repairSpeech = true,
            spokenPunctuation = punctuation,
            spokenLists = lists,
        )

    /** An item's capital comes before the user's vocabulary, so a saved spelling wins. */
    @Test
    fun `keeps saved spellings`() {
        for (styledUpstream in listOf(false, true)) {
            assertEquals(
                "1. iPhone\n2. eBay",
                DictatedTranscript.finished(
                    "first iphone second ebay",
                    style = WritingStyle.FORMAL,
                    language = "en",
                    styledUpstream = styledUpstream,
                    repairSpeech = true,
                    spokenLists = true,
                    vocabulary = listOf("iPhone", "eBay"),
                ),
            )
        }
    }

    /** A list that is not in order is not a list, even when an in-order run hides inside it. */
    @Test
    fun `out of order is left alone`() {
        val text = "First, buy milk. Third, pay rent. Second, call mom."
        assertEquals(text, SpokenLists.format(text))
    }
}
