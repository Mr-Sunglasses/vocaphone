package com.vocahq.vocaphone.core

import java.io.File
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * `assets/dictation/capitals.json`, which `DictationCapitalsFixtureTests.swift`
 * reads too, so both apps capitalize finished dictation the same way. Every
 * file in `assets/dictation/` is read from the repository like this one.
 */
class DictationCapitalsFixtureTest {
    private val document = JSONObject(File(root, "capitals.json").readText())

    private fun cases(name: String) =
        document.getJSONArray(name).let { array -> List(array.length()) { array.getJSONObject(it) } }

    @Test
    fun `non-terminal words`() {
        val cases = cases("nonTerminal")
        assertTrue(cases.isNotEmpty())
        for (case in cases) {
            val word = case.getString("word")
            assertEquals(word, case.getBoolean("expected"), SentenceAbbreviations.isNonTerminal(word))
        }
    }

    @Test
    fun pronoun() {
        val cases = cases("pronoun")
        assertTrue(cases.isNotEmpty())
        for (case in cases) {
            val text = case.getString("text")
            assertEquals(text, case.getString("expected"), PronounCasing.capitalizingPronoun(text))
        }
    }

    @Test
    fun finished() {
        val cases = cases("finished")
        assertTrue(cases.isNotEmpty())
        // Every mismatch at once, not just the first: a rule change usually moves several.
        val mismatches = mutableListOf<String>()
        for (case in cases) {
            val expected = case.getJSONObject("expected")
            for (styleName in expected.keys().asSequence().sorted()) {
                val style = WritingStyle.entries.first { it.wireValue == styleName }
                val finished = DictatedTranscript.finished(
                    case.getString("raw"),
                    style = style,
                    language = case.optString("language", "en"),
                    styledUpstream = case.optBoolean("styledUpstream", false),
                    repairSpeech = case.optBoolean("repairSpeech", false),
                    numbersAsDigits = false,
                    spokenEmoji = false,
                    isDictionaryWord = { false },
                )
                val want = expected.getString(styleName)
                if (finished != want) {
                    mismatches += "${case.getString("name")} · $styleName\n  expected: $want\n  actual:   $finished"
                }
            }
        }
        assertTrue(mismatches.joinToString("\n"), mismatches.isEmpty())
    }

    private companion object {
        val root: File = generateSequence(File("").absoluteFile) { it.parentFile }
            .map { File(it, "assets/dictation") }
            .first { File(it, "capitals.json").isFile }
    }
}
