package com.vocahq.vocaphone.local

import java.io.File
import kotlin.math.sin
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * `assets/dictation/seams.json`, which `DictationSeamsFixtureTests.swift` reads
 * too, so both apps join the windows of a long recording the same way.
 */
class DictationSeamsFixtureTest {
    private val document = JSONObject(File(root, "seams.json").readText())

    private fun cases(name: String) =
        document.getJSONArray(name).let { array -> List(array.length()) { array.getJSONObject(it) } }

    @Test
    fun merge() {
        val cases = cases("merge")
        assertTrue(cases.isNotEmpty())
        // Every mismatch at once, not just the first: a rule change usually moves several.
        val mismatches = mutableListOf<String>()
        for (case in cases) {
            val merged = SherpaTranscriptMerger.append(
                case.getString("existing"),
                case.getString("next"),
                deduplicateOverlap = case.optBoolean("deduplicate", true),
                cutInSpeech = when (val cut = case.getString("cut")) {
                    "speech" -> true
                    "silence" -> false
                    else -> error("cut: $cut")
                },
                language = case.optString("language", ""),
            )
            val want = case.getString("expected")
            if (merged != want) {
                mismatches += "${case.getString("name")}\n  expected: $want\n  actual:   $merged"
            }
        }
        assertTrue(mismatches.joinToString("\n"), mismatches.isEmpty())
    }

    @Test
    fun pause() {
        val cases = cases("pause")
        assertTrue(cases.isNotEmpty())
        for (case in cases) {
            val samples = samples(case.getJSONArray("segments"))
            val index = (case.getDouble("at") * SherpaLongAudio.SAMPLE_RATE).toInt()
            assertEquals(case.getString("name"), case.getBoolean("expected"), SeamRepair.isPause(samples, index))
        }
    }

    /** Each `[seconds, amplitude]` segment as `amplitude * sin(n * 0.3)`, `n` counted from the start. */
    private fun samples(segments: org.json.JSONArray): FloatArray {
        val result = mutableListOf<Float>()
        for (index in 0 until segments.length()) {
            val segment = segments.getJSONArray(index)
            val count = (segment.getDouble(0) * SherpaLongAudio.SAMPLE_RATE).toInt()
            val amplitude = segment.getDouble(1)
            repeat(count) { result += (amplitude * sin(result.size * 0.3)).toFloat() }
        }
        return result.toFloatArray()
    }

    private companion object {
        val root: File = generateSequence(File("").absoluteFile) { it.parentFile }
            .map { File(it, "assets/dictation") }
            .first { File(it, "seams.json").isFile }
    }
}
