package com.vocahq.vocaphone.core

import com.vocahq.vocaphone.settings.VocaPhoneSettings
import com.vocahq.vocaphone.writing.PosTagger
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** `assets/dictation/spoken_punctuation.json`, which `SpokenPunctuationTests.swift` reads too. */
class SpokenPunctuationTest {

    @Test
    fun stage() {
        val cases = FinishingFixtures.cases("spoken_punctuation.json", "apply")
        assertTrue(cases.size > 40)
        for (case in cases) {
            val text = case.getString("text")
            assertEquals(text, case.getString("expected"), SpokenPunctuation.apply(text))
        }
    }

    @Test
    fun funnel() {
        val cases = FinishingFixtures.cases("spoken_punctuation.json", "funnel")
        assertTrue(cases.isNotEmpty())
        for (case in cases) {
            val text = case.getString("text")
            val style = style(case.getString("style"))
            val finished = DictatedTranscript.finished(
                text,
                style = style,
                language = case.optString("language", "en"),
                repairSpeech = true,
                spokenPunctuation = true,
            )
            assertEquals("$text · $style", case.getString("expected"), finished)
        }
    }

    /** A named stop survives the join of a sentence split at a pause, with the word list and tagger the app loads. */
    @Test
    fun pauseStops() {
        val cases = FinishingFixtures.cases("spoken_punctuation.json", "pauseStops")
        assertTrue(cases.isNotEmpty())
        val assets = FinishingFixtures.root.parentFile
        val words = File(assets, "keyboard/en.txt").readLines()
            .map { it.trim().lowercase() }.filter { it.isNotEmpty() }.toHashSet()
        val tagger = PosTagger.parse(File(assets, "keyboard/en-pos.bin").readBytes())
        for (case in cases) {
            val text = case.getString("text")
            val finished = DictatedTranscript.finished(
                text,
                style = style(case.getString("style")),
                language = "en",
                repairSpeech = true,
                spokenPunctuation = true,
                isDictionaryWord = { it in words },
                pauseStopRepair = true,
                posTagger = { tagger },
            )
            assertEquals(text, case.getString("expected"), finished)
        }
    }

    /** A dictated break at either end reaches the field; ordinary trimming is unchanged without the setting. */
    @Test
    fun insertion() {
        val cases = FinishingFixtures.cases("spoken_punctuation.json", "insertion")
        assertTrue(cases.isNotEmpty())
        for (case in cases) {
            val text = case.getString("text")
            val finished = DictatedTranscript.finished(
                text,
                style = WritingStyle.FORMAL,
                language = "en",
                repairSpeech = true,
                spokenPunctuation = true,
            )
            val inserted = TextInsertion.preparedTranscript(
                finished,
                case.getString("before"),
                case.getString("after"),
                keepsEdgeBreaks = true,
            )
            assertEquals(text, case.getString("expected"), inserted)
            // The floating mic's path: the whole field, spliced at the cursor.
            val before = case.getString("before")
            val after = case.getString("after")
            val plan = TextInsertion.plan(before + after, before.length, before.length, finished, keepsEdgeBreaks = true)
            assertEquals("$text · floating", before + case.getString("expected") + after, plan?.updatedText)
        }
        assertEquals(null, TextInsertion.plan("Dear Sam,", 9, 9, "\n\n"))
        // The floating mic's path in a one-line field: no plan, so the field
        // and its selection are never set to anything.
        assertEquals(
            null,
            TextInsertion.plan("Dear Sam,", 0, 4, "\n\n", InsertionFit.Field.SINGLE_LINE, keepsEdgeBreaks = true),
        )
        assertEquals("Hello.", TextInsertion.preparedTranscript("Hello.\n", "", ""))
    }

    /**
     * The insertion fit and a dictated break together: after a break the text
     * starts a new line and before one it ends its line, so neither side is
     * fitted to the sentence around the cursor; a one-line field trims them.
     */
    @Test
    fun `insertion with fit`() {
        val cases = FinishingFixtures.cases("spoken_punctuation.json", "insertionFit")
        assertTrue(cases.isNotEmpty())
        val style = InsertionFit.Style(capitalizes = true, english = true)
        for (case in cases) {
            val text = case.getString("text")
            val finished = DictatedTranscript.finished(
                text,
                style = WritingStyle.FORMAL,
                language = "en",
                repairSpeech = true,
                spokenPunctuation = true,
            )
            val field = InsertionFit.Field.entries.first { it.wireValue == case.getString("field") }
            val inserted = TextInsertion.preparedTranscript(
                finished,
                case.getString("before"),
                case.getString("after"),
                field,
                style,
                keepsEdgeBreaks = true,
            )
            assertEquals("$text · $field", case.getString("expected"), inserted)
        }
    }

    /**
     * Every spoken mark survives exactly as named, wherever it stands, in every
     * style and with Clean up speech on or off: repair, grammar and the styles
     * never rewrite it.
     */
    @Test
    fun `dictated marks survive the funnel`() {
        val matrix = org.json.JSONObject(java.io.File(FinishingFixtures.root, "spoken_punctuation.json").readText())
            .getJSONObject("matrix")
        val word = matrix.getString("word")
        val marks = matrix.getJSONArray("marks")
        val templates = matrix.getJSONArray("templates")
        val styles = matrix.getJSONArray("styles")
        val repairs = matrix.getJSONArray("repairSpeech")
        val failures = mutableListOf<String>()
        var count = 0
        for (m in 0 until marks.length()) for (t in 0 until templates.length()) {
            for (s in 0 until styles.length()) for (r in 0 until repairs.length()) {
                val mark = marks.getJSONObject(m)
                val text = templates.getJSONObject(t).getString("text").replace("{mark}", mark.getString("name"))
                val style = WritingStyle.entries.first { it.wireValue == styles.getString(s) }
                val finished = DictatedTranscript.finished(
                    text,
                    style = style,
                    language = "en",
                    repairSpeech = repairs.getBoolean(r),
                    spokenPunctuation = true,
                )
                count += 1
                val at = finished.lowercase().indexOf(word)
                val named = finished.getOrNull(at + word.length)?.toString()
                val after = finished.getOrNull(at + word.length + 1)
                if (at < 0 || named != mark.getString("mark") || (after != null && after != ' ' && after != '\n')) {
                    failures += "$text · $style · repair ${repairs.getBoolean(r)} → ${finished.replace("\n", "\\n")}"
                }
            }
        }
        assertTrue(count >= 280)
        assertTrue(failures.joinToString("\n"), failures.isEmpty())
    }

    /** With spoken emoji on as well, a dictated break survives the emoji stage, between two glyphs and after the last one. */
    @Test
    fun `with spoken emoji`() {
        val cases = FinishingFixtures.cases("spoken_punctuation.json", "emoji")
        assertTrue(cases.isNotEmpty())
        for (case in cases) {
            val text = case.getString("text")
            val finished = DictatedTranscript.finished(
                text,
                style = style(case.getString("style")),
                language = "en",
                repairSpeech = true,
                spokenPunctuation = true,
                spokenEmoji = true,
            )
            assertEquals(text, case.getString("expected"), finished)
        }
    }

    /** Off, the names stay words: the setting is what turns them into marks. */
    @Test
    fun `off by default`() {
        assertFalse(VocaPhoneSettings().spokenPunctuation)
        assertEquals(
            "Hi dana comma thanks.",
            DictatedTranscript.finished("hi dana comma thanks", style = WritingStyle.FORMAL, language = "en", repairSpeech = true),
        )
    }

    private fun style(name: String): WritingStyle = when (name) {
        "veryCasual" -> WritingStyle.VERY_CASUAL
        else -> WritingStyle.valueOf(name.uppercase())
    }
}
