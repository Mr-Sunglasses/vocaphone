package com.vocahq.vocaphone.core

import com.vocahq.vocaphone.writing.PosTagger
import java.io.File
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * `assets/dictation/false_stops.json`, which `DictationFalseStopsFixtureTests.swift`
 * reads too, so both apps join the same sentences split at a pause. Read from
 * the repository, as every file in `assets/dictation/` is.
 */
class DictationFalseStopsFixtureTest {
    private val document = JSONObject(File(root, "dictation/false_stops.json").readText())

    private fun cases(name: String) =
        document.getJSONArray(name).let { array -> List(array.length()) { array.getJSONObject(it) } }

    private fun lexicon(userWords: Set<String> = emptySet(), useTagger: Boolean = true) = FalseStopRepair.Lexicon(
        isKnownWord = { it in englishWords },
        userWords = userWords,
        tagger = { if (useTagger) tagger else null },
    )

    @Test
    fun repair() {
        val cases = cases("repair")
        assertTrue(cases.isNotEmpty())
        // Every mismatch at once, not just the first: a rule change usually moves several.
        val mismatches = mutableListOf<String>()
        for (case in cases) {
            val text = case.getString("text")
            val userWords = case.optJSONArray("userWords")?.let { array -> List(array.length()) { array.getString(it) }.toSet() }
            val result = FalseStopRepair.repair(text, lexicon(userWords.orEmpty(), case.optBoolean("tagger", true)))
            val want = case.getString("expected")
            if (result.text != want) {
                mismatches += "${case.getString("note")}\n  expected: $want\n  actual:   ${result.text}"
            }
            if (case.has("joined") && result.joined != case.getInt("joined")) {
                mismatches += "${case.getString("note")}: joined ${result.joined}, expected ${case.getInt("joined")}"
            }
        }
        assertTrue(mismatches.joinToString("\n"), mismatches.isEmpty())
    }

    @Test
    fun finished() {
        val cases = cases("finished")
        assertTrue(cases.isNotEmpty())
        val mismatches = mutableListOf<String>()
        for (case in cases) {
            val expected = case.getJSONObject("expected")
            for (styleName in expected.keys().asSequence().sorted()) {
                val finished = DictatedTranscript.finished(
                    case.getString("raw"),
                    style = WritingStyle.entries.first { it.wireValue == styleName },
                    language = case.optString("language", "en"),
                    styledUpstream = case.optBoolean("styledUpstream", false),
                    repairSpeech = case.optBoolean("repairSpeech", true),
                    numbersAsDigits = false,
                    spokenEmoji = false,
                    isDictionaryWord = { it in englishWords },
                    pauseStopRepair = case.optBoolean("pauseStopRepair", true),
                    posTagger = { tagger },
                )
                val want = expected.getString(styleName)
                if (finished != want) {
                    mismatches += "${case.getString("name")} · $styleName\n  expected: $want\n  actual:   $finished"
                }
            }
        }
        assertTrue(mismatches.joinToString("\n"), mismatches.isEmpty())
    }

    /**
     * Do no harm, as `WritingCleanTextTest`'s 2% gate: on correctly punctuated
     * English (`tools/grammar-eval/clean_en.jsonl`) at most 0.5% of the
     * sentences may change, alone or followed by the next one (a real stop
     * between two right sentences is exactly what the rules must keep).
     */
    @Test
    fun correctTextIsAlmostNeverChanged() {
        val lines = cleanLines()
        assertTrue(lines.size >= 300)
        val texts = lines + lines.zipWithNext { a, b -> "$a $b" }
        val lexicon = lexicon()
        val changed = texts.filter { FalseStopRepair.repair(it, lexicon).text != it }
        assertTrue("${changed.size} of ${texts.size} changed:\n" + changed.joinToString("\n"), changed.size <= texts.size * 0.005)
    }

    /**
     * The 5 ms budget for a 500-word transcript, tagger already loaded: the
     * correct lines of `clean_en.jsonl` until 500 words, with one passage of
     * six pause stops (four of them joined) in the middle. The best of five
     * runs, so a busy host does not fail it. A shared CI runner gets 20 ms.
     */
    @Test
    fun fiveHundredWordsTakeUnderFiveMilliseconds() {
        val text = fiveHundredWords()
        val lexicon = lexicon()
        assertEquals(4, FalseStopRepair.repair(text, lexicon).joined)
        // Warm the JIT: the budget is for the code, not for compiling it.
        repeat(20) { FalseStopRepair.repair(text, lexicon) }
        var best = Long.MAX_VALUE
        repeat(5) {
            val start = System.nanoTime()
            FalseStopRepair.repair(text, lexicon)
            best = minOf(best, System.nanoTime() - start)
        }
        val budget = if (System.getenv("CI") == null) 5_000_000L else 20_000_000L
        assertTrue("best of 5: ${best / 1_000_000.0} ms", best < budget)
    }

    /** As `fiveHundredWords()` in DictationFalseStopsFixtureTests.swift. */
    private fun fiveHundredWords(): String {
        val passage = "We can meet this week. But not today. Check the. Logs before you push. " +
            "I stayed home. Because the server was down. I was going to call her. But the line was busy. " +
            "I left the keys there. On the kitchen table. Okay. And thanks."
        val parts = mutableListOf<String>()
        var words = 0
        for (line in cleanLines()) {
            if (words >= 500) break
            parts += line
            words += line.split(' ').size
            if (parts.size == 20) {
                parts += passage
                words += passage.split(' ').size
            }
        }
        return parts.joinToString(" ")
    }

    private fun cleanLines(): List<String> = File(root, "../tools/grammar-eval/clean_en.jsonl").readLines()
        .filter { it.isNotBlank() }
        .map { JSONObject(it).getString("input") }

    @Test
    fun aDictationWithNoCandidateStopNeverLoadsTheTagger() {
        var loads = 0
        val lexicon = FalseStopRepair.Lexicon(isKnownWord = { it in englishWords }, tagger = { loads++; tagger })
        FalseStopRepair.repair("We shipped it on Friday and it works.", lexicon)
        assertEquals(0, loads)
        FalseStopRepair.repair("We need milk and bread. And eggs. Or rice. With beans.", lexicon)
        assertEquals(1, loads)
    }

    private companion object {
        val root: File = generateSequence(File("").absoluteFile) { it.parentFile }
            .map { File(it, "assets") }
            .first { File(it, "dictation/false_stops.json").isFile }
        val englishWords: Set<String> = File(root, "keyboard/en.txt").readLines()
            .map { it.trim().lowercase() }.filter { it.isNotEmpty() }.toHashSet()
        val tagger: PosTagger = PosTagger.parse(File(root, "keyboard/en-pos.bin").readBytes())
    }
}
